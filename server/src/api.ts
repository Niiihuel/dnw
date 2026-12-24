// Lo que la app le pide al servidor. Todo dato binario viaja en base64.
import type { S3Client, SQL, TransactionSQL } from "bun";
import { Elysia, t } from "elysia";
import { type Space, within } from "./database.ts";
import { Live } from "./live.ts";
import type { Notice } from "./notify.ts";

type Me = Space & { user: string; device: string; reader: boolean };

export type Dependencies = {
  database: SQL;
  /** El bucket, por la red interna. */
  files: S3Client;
  /** El mismo bucket con la dirección pública: solo firma. */
  links: S3Client;
  /** Le avisa a la otra persona, sin hacer esperar a la que pide. */
  notify: (from: Space & { user: string }, notice: Notice) => void;
  /** La dirección es pública: sin este tope, cualquiera podría crear un espacio en este servidor. */
  maxSpaces: number;
};

// Swift los escribe en mayúsculas y PostgreSQL en minúsculas. Acá importa: son parte del nombre de los archivos.
const uuid = t.Transform(t.String({ format: "uuid" })).Decode((id) => id.toLowerCase()).Encode((id) => id);
const secret = t.String({ pattern: "^[A-Za-z0-9+/]{43}=$" }); // 32 bytes
const bytes = (max: number) => t.String({ pattern: "^[A-Za-z0-9+/]+={0,2}$", maxLength: Math.ceil(max / 3) * 4 });
const hex = t.String({ pattern: "^[0-9a-fA-F]+$", minLength: 32, maxLength: 512 });
const entering = { user: uuid, device: uuid, reader: secret };

const decode = (base64: string) => Buffer.from(base64, "base64");
const hash = (base64: string) => new Bun.CryptoHasher("sha256").update(decode(base64)).digest();

export function api({ database, files, links, notify, maxSpaces }: Dependencies) {
  const as = <T>(who: Space, work: (tx: TransactionSQL) => Promise<T>) => within(database, who, work);
  const live = new Live();

  const signed = ({ space }: Space, drawing: string, method: "GET" | "PUT") => {
    const link = (file: string) => links.presign(`${space}/${drawing}/${file}`, { method, expiresIn: 600 });
    return { preview: link("preview"), document: link("document") };
  };

  /** Deja entrar a este teléfono y cierra la sesión del anterior: cada persona usa uno. */
  async function enter(tx: TransactionSQL, who: Space & { user: string }, body: { device: string; reader: string }, token: string) {
    await tx`delete from devices where user_id = ${who.user} and id <> ${body.device}`;
    await tx`insert into devices (id, space_id, user_id, token_hash, reader_hash)
             values (${body.device}, ${who.space}, ${who.user}, ${hash(token)}, ${hash(body.reader)}) on conflict (id) do nothing`;
  }

  // El teléfono elige su token al azar y el servidor guarda el hash. Así, si se pierde una respuesta, reintentar el
  // mismo pedido no cambia nada.
  const withToken = new Elysia().resolve({ as: "scoped" }, ({ headers, status }) => {
    const token = /^Bearer ([A-Za-z0-9+/]{43}=)$/.exec(headers.authorization ?? "")?.[1];
    return token ? { token } : status(401, { error: "session" });
  });

  // Veinte por minuto por cada espacio que admite.
  // shortcut: un límite para todos juntos. Si alguien lo usa para no dejar entrar a nadie, pasarlo a uno por dirección.
  const attempts: number[] = [];
  const entrance = new Elysia().use(withToken).onBeforeHandle(({ status }) => {
    const now = Date.now();
    while (attempts[0]! < now - 60_000) attempts.shift();
    if (attempts.length >= 20 * maxSpaces) return status(429, { error: "slow-down" });
    attempts.push(now);
  })
    .post("/spaces", async ({ body, token, status }) => {
      const opened = await as(body, async (tx) => {
        const [known] = await tx`select space_id from sign_in(${hash(token)})`;
        if (known) return known.space_id === body.space;
        const [{ open }] = await tx`select open_space(${body.space}, ${maxSpaces}) as open`;
        if (!open) return false;
        await tx`insert into users (id, space_id, slot) values (${body.user}, ${body.space}, 1)`;
        await enter(tx, body, body, token);
        return true;
      });
      return opened ? status(204) : status(403, { error: "server-taken" });
    }, { body: t.Object({ space: uuid, ...entering }) })

    .post("/join", async ({ body, token, status }) => {
      const [code] = await database`select * from use_code(${hash(body.lookup)}, ${body.device})`;
      if (!code) return status(404, { error: "code" });
      const who = { space: code.space_id as string, user: (code.user_id ?? body.user) as string };
      const isNew = await as(who, async (tx) => {
        // El lugar que deja libre quien ya está: si alguien borró su cuenta, puede ser el primero.
        const added = code.user_id ? [] : await tx`insert into users (id, space_id, slot)
          values (${who.user}, ${who.space}, (select 3 - slot from users where id <> ${who.user} limit 1)) on conflict (id) do nothing returning id`;
        await enter(tx, who, body, token);
        return added.length > 0;
      });
      live.close(who);
      if (isNew) notify(who, { key: "joined" });
      return { ...who, key: (code.wrapped_key as Buffer).toString("base64") };
    }, { body: t.Object({ lookup: secret, ...entering }) })

    .post("/recover", async ({ body, token, status }) => {
      const [found] = await database`select * from find_recovery(${hash(body.proof)})`;
      if (!found) return status(404, { error: "recovery" });
      const who = { space: found.space_id as string, user: found.user_id as string };
      await as(who, (tx) => enter(tx, who, body, token));
      live.close(who);
      return { ...who, key: (found.wrapped_key as Buffer).toString("base64") };
    }, { body: t.Object({ proof: secret, device: uuid, reader: secret }) })

    .post("/session", async ({ body, token, status }) => {
      const [{ ok }] = await database`select rotate_token(${hash(token)}, ${hash(body.next)}) as ok`;
      return ok ? status(204) : status(401, { error: "session" });
    }, { body: t.Object({ next: secret }) });

  const signIn = async (token: string) => {
    const [row] = await database`select * from sign_in(${hash(token)})`;
    return row && ({ space: row.space_id, user: row.user_id, device: row.device_id, reader: row.reader } as Me);
  };

  // Lo que también pueden pedir los widgets y la extensión de avisos.
  const readers = new Elysia().use(withToken)
    .resolve(async ({ token, status }) => {
      const me = await signIn(token);
      return me ? { me } : status(401, { error: "session" });
    })
    .get("/latest", ({ me }) => as(me, async (tx) => {
      const [drawing] = await tx`select id, author_id, sent_at from drawings
        where author_id <> ${me.user} and sent_at is not null order by sent_at desc limit 1`;
      return { drawing: drawing ? { id: drawing.id as string, author: drawing.author_id as string, sentAt: +drawing.sent_at, ...signed(me, drawing.id, "GET") } : null };
    }))
    .get("/drawings/:id", ({ me, params, status }) => as(me, async (tx) => {
      const [drawing] = await tx`select id from drawings where id = ${params.id}`;
      return drawing ? signed(me, params.id, "GET") : status(404, { error: "drawing" });
    }), { params: t.Object({ id: uuid }) })
    .put("/push", ({ me, body, status }) => as(me, async (tx) => {
      for (const [kind, token] of Object.entries(body)) {
        await tx`delete from push_tokens where token = ${token} and device_id <> ${me.device}`;
        await tx`insert into push_tokens (device_id, space_id, kind, token) values (${me.device}, ${me.space}, ${kind}, ${token})
                 on conflict (device_id, kind) do update set token = excluded.token`;
      }
      return status(204);
    }), { body: t.Object({ alert: t.Optional(hex), widgets: t.Optional(hex) }) });

  const members = new Elysia().use(withToken)
    .resolve(async ({ token, status }) => {
      const me = await signIn(token);
      if (!me) return status(401, { error: "session" });
      return me.reader ? status(403, { error: "read-only" }) : { me };
    })
    .get("/changes", ({ me, query }) => as(me, async (tx) => {
      // Primero el contador: si algo cambia en el medio, se vuelve a pedir y no se pierde.
      const [space] = await tx`select rev from spaces`;
      const users = await tx`select id, profile, rev > ${query.since} as changed from users order by slot`;
      const drawings = await tx`select id, author_id, sent_at, loved_at from drawings where rev > ${query.since} and sent_at is not null order by rev`;
      return {
        rev: Number(space.rev),
        // Quiénes están. Si falta alguien que el teléfono conocía, borró su cuenta.
        members: users.map((row: any) => row.id as string),
        users: users.filter((row: any) => row.changed).map((row: any) => ({ id: row.id as string, profile: row.profile ? (row.profile as Buffer).toString("base64") : null })),
        drawings: drawings.map((row: any) => ({ id: row.id as string, author: row.author_id as string, sentAt: +row.sent_at, loved: row.loved_at !== null })),
      };
    }), { query: t.Object({ since: t.Integer({ minimum: 0 }) }) })

    .put("/me", ({ me, body, status }) => as(me, async (tx) => {
      await tx`update users set profile = ${decode(body.profile)} where id = ${me.user}`;
      if (body.recovery) await tx`update users set recovery_hash = ${hash(body.recovery.proof)}, recovery_key = ${decode(body.recovery.key)} where id = ${me.user}`;
      return status(204);
    }), { body: t.Object({ profile: bytes(400_000), recovery: t.Optional(t.Object({ proof: secret, key: bytes(200) })) }) })

    // Borra su perfil, su teléfono y sus dibujos. Lo de la otra persona queda; si no queda nadie, se va el espacio entero.
    .delete("/me", async ({ me, status }) => {
      // Primero los archivos: si algo falla, el teléfono reintenta y no queda ninguno suelto.
      const mine = await as(me, (tx) => tx`select id from drawings where author_id = ${me.user}`);
      await Promise.all(mine.flatMap(({ id }: { id: string }) => ["preview", "document"].map((file) => files.delete(`${me.space}/${id}/${file}`))));
      await as(me, async (tx) => {
        await tx`delete from users where id = ${me.user}`;
        await tx`update spaces set rev = rev + 1`;
        await tx`delete from spaces where not exists (select from users)`;
      });
      live.close(me);
      return status(204);
    })

    // Un código para la otra persona: la invita si nunca entró, y si no, la deja entrar desde un teléfono nuevo.
    .post("/codes", ({ me, body }) => as(me, async (tx) => {
      const [other] = await tx`select id from users where id <> ${me.user}`;
      await tx`delete from access_codes`;
      const [code] = await tx`insert into access_codes (lookup_hash, space_id, user_id, wrapped_key)
        values (${hash(body.lookup)}, ${me.space}, ${other?.id ?? null}, ${decode(body.key)}) returning expires_at`;
      return { expiresAt: +code.expires_at };
    }), { body: t.Object({ lookup: secret, key: bytes(200) }) })

    .group("/drawings/:id", { params: t.Object({ id: uuid }) }, (drawing) => drawing
      .post("", ({ me, params, status }) => as(me, async (tx) => {
        await tx`insert into drawings (id, space_id, author_id) values (${params.id}, ${me.space}, ${me.user}) on conflict (id) do nothing`;
        const [mine] = await tx`select id from drawings where id = ${params.id} and author_id = ${me.user}`;
        return mine ? signed(me, params.id, "PUT") : status(409, { error: "drawing" });
      }))
      .post("/sent", async ({ me, params, status }) => {
        const there = await Promise.all(["preview", "document"].map((file) => files.exists(`${me.space}/${params.id}/${file}`)));
        if (!there.every(Boolean)) return status(409, { error: "incomplete" });
        const [first, next] = await as(me, async (tx) => [
          await tx`update drawings set sent_at = now() where id = ${params.id} and author_id = ${me.user} and sent_at is null returning id`,
          // Si era el lienzo compartido, el próximo empieza vacío.
          await tx`update spaces set canvas = gen_random_uuid() where canvas = ${params.id} returning canvas`,
        ]);
        if (first.length) notify(me, { key: "drawing", drawing: params.id });
        if (next.length) live.tell(me, next[0].canvas);
        return status(204);
      })
      .put("/love", async ({ me, params, body, status }) => {
        const changed = await as(me, (tx) => tx`update drawings set loved_at = ${body.loved ? new Date() : null}
          where id = ${params.id} and author_id <> ${me.user} and sent_at is not null and (loved_at is not null) <> ${body.loved} returning id`);
        if (changed.length && body.loved) notify(me, { key: "loved", drawing: params.id });
        return status(204);
      }, { body: t.Object({ loved: t.Boolean() }) }))

    .ws("/live", {
      async open(line) {
        const { me } = line.data;
        live.enter(me, line);
        if (live.shouldInvite(me)) notify(me, { key: "live" });
        const [space] = await as(me, (tx) => tx`select canvas from spaces`);
        live.tell(me, space.canvas);
      },
      message(line, message) {
        if (Buffer.isBuffer(message)) live.pass(line.data.me, message);
      },
      async close(line) {
        const { me } = line.data;
        live.leave(me, line);
        const [space] = await as(me, (tx) => tx`select canvas from spaces`);
        // Sin espacio, borró su cuenta la última persona.
        if (space) live.tell(me, space.canvas);
      },
    });

  return new Elysia().use(entrance).use(readers).use(members);
}
