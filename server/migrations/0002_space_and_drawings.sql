-- El espacio de dos personas, sus teléfonos y sus dibujos.
--
-- El contenido llega cifrado desde el teléfono y el servidor no lo puede leer: el perfil, la clave del espacio y los
-- archivos. De los tokens y los códigos guarda solo el hash.
-- rev = último cambio de la fila. El teléfono pide "todo lo que tenga rev mayor al último que vi".

create function my_space() returns uuid language sql stable
  return nullif(current_setting('app.space_id', true), '')::uuid;

create table spaces (
  id         uuid primary key,
  rev        bigint not null default 0,
  canvas     uuid not null default gen_random_uuid(),  -- el lienzo compartido: al mandarlo pasa a ser un dibujo con este id
  created_at timestamptz not null default now()
);

create table users (
  id            uuid primary key,
  space_id      uuid not null references spaces on delete cascade,
  slot          smallint not null check (slot in (1, 2)),
  profile       bytea,                    -- null hasta que termina la bienvenida
  recovery_hash bytea unique,             -- de la prueba que sale del código de recuperación
  recovery_key  bytea,                    -- la clave del espacio, cifrada con ese código
  rev           bigint not null,
  created_at    timestamptz not null default now(),
  unique (space_id, slot)                 -- máximo dos personas, aunque entren a la vez
);

create table devices (
  id            uuid primary key,
  space_id      uuid not null references spaces on delete cascade,
  user_id       uuid not null references users on delete cascade,
  token_hash    bytea not null unique,    -- el de la app: rota
  previous_hash bytea unique,             -- el que reemplazó; si reaparece, alguien tiene una copia
  rotated_at    timestamptz not null default now(),
  reader_hash   bytea not null unique     -- el de los widgets y los avisos: no rota y casi no puede escribir
);

create table push_tokens (
  device_id uuid not null references devices on delete cascade,
  space_id  uuid not null references spaces on delete cascade,
  kind      text not null check (kind in ('alert', 'widgets')),
  token     text not null,
  primary key (device_id, kind)
);

-- Un código para que entre la otra persona, por primera vez o desde un teléfono nuevo.
create table access_codes (
  lookup_hash bytea primary key,          -- el código en sí nunca llega al servidor
  space_id    uuid not null references spaces on delete cascade,
  user_id     uuid references users on delete cascade,   -- null: todavía no entró nunca
  wrapped_key bytea not null,             -- la clave del espacio, cifrada con el código
  expires_at  timestamptz not null default now() + interval '10 minutes',
  used_by     uuid                        -- el teléfono que lo usó: puede reintentar, los demás no
);

-- Sus dos archivos, la vista previa y los trazos, están en el bucket como <space_id>/<id>/preview y .../document.
create table drawings (
  id         uuid primary key,            -- lo genera el teléfono: reenviar no duplica
  space_id   uuid not null references spaces on delete cascade,
  author_id  uuid not null references users on delete cascade,
  sent_at    timestamptz,                 -- null hasta que subieron los dos archivos
  loved_at   timestamptz,
  rev        bigint not null,
  created_at timestamptz not null default now()
);

-- ───────────── Orden de los cambios ─────────────

-- El update deja la fila del espacio bloqueada hasta el commit, así que los cambios se confirman en el mismo orden que
-- su rev. Con una secuencia común, el 7 podría confirmarse después del 8 y el teléfono nunca lo pediría.
create function bump_rev() returns trigger language plpgsql as $$
begin
  update spaces set rev = rev + 1 where id = new.space_id returning rev into new.rev;
  return new;
end $$;

create trigger rev before insert or update on users for each row execute function bump_rev();
create trigger rev before insert or update on drawings for each row execute function bump_rev();
create index on users (space_id, rev);
create index on drawings (space_id, rev);

-- ───────────── Quién ve qué ─────────────

-- El servidor fija app.space_id en cada transacción según la sesión. Sin eso no se ve ninguna fila, y una consulta que
-- se olvide del filtro tampoco muestra datos ajenos: lo aplica la base.
grant select, insert, update, delete on spaces, users, devices, push_tokens, access_codes, drawings to app;

alter table spaces enable row level security;
create policy same_space on spaces using (id = my_space());

do $$
declare t text;
begin
  foreach t in array array['users', 'devices', 'push_tokens', 'access_codes', 'drawings'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy same_space on %I using (space_id = my_space())', t);
  end loop;
end $$;

-- ───────────── Antes de saber de qué espacio se trata ─────────────

-- Estas funciones corren como dueñas de las tablas. Son las únicas que miran fuera de un espacio, y todas exigen el
-- hash de un secreto que solo tiene el teléfono, salvo las que abren un espacio nuevo y borran los códigos vencidos.

create function sign_in(hash bytea) returns table (space_id uuid, user_id uuid, device_id uuid, reader boolean)
language sql stable security definer set search_path = public, pg_temp as $$
  select d.space_id, d.user_id, d.id, d.reader_hash = hash from devices d
  where d.rotated_at > now() - interval '90 days'
    and (d.token_hash = hash or d.reader_hash = hash
         -- Un pedido que ya había salido cuando la app cambió el token.
         or (d.previous_hash = hash and d.rotated_at > now() - interval '1 minute'))
$$;

create function rotate_token(old_hash bytea, new_hash bytea) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update devices set previous_hash = token_hash, token_hash = new_hash, rotated_at = now()
  where token_hash = old_hash and rotated_at > now() - interval '90 days';
  if found then return true; end if;
  -- Se perdió la respuesta y el teléfono reintenta con los mismos dos.
  if exists (select from devices where token_hash = new_hash and previous_hash = old_hash) then return true; end if;
  -- Un token ya reemplazado: hay una copia dando vueltas. Se cierra la sesión y la persona entra con su código.
  delete from devices where previous_hash = old_hash;
  return false;
end $$;

create function open_space(new_id uuid, max_spaces int) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  lock table spaces in share row exclusive mode;  -- dos a la vez no pueden ser los dos el último
  if (select count(*) from spaces) >= max_spaces then return false; end if;
  insert into spaces (id) values (new_id);
  return true;
end $$;

create function use_code(hash bytea, device uuid) returns table (space_id uuid, user_id uuid, wrapped_key bytea)
language sql security definer set search_path = public, pg_temp as $$
  update access_codes c set used_by = device
  where c.lookup_hash = hash and c.expires_at > now() and (c.used_by is null or c.used_by = device)
  returning c.space_id, c.user_id, c.wrapped_key
$$;

create function find_recovery(hash bytea) returns table (space_id uuid, user_id uuid, wrapped_key bytea)
language sql stable security definer set search_path = public, pg_temp as $$
  select u.space_id, u.id, u.recovery_key from users u where u.recovery_hash = hash
$$;

create function forget_expired_codes() returns void
language sql security definer set search_path = public, pg_temp as $$
  delete from access_codes where expires_at < now()
$$;
