-- El rol con el que entra el servidor. No es dueño de las tablas, así que las políticas de acceso por espacio
-- (desde la fase 1) siempre se le aplican. Los roles son de todo el PostgreSQL y no de una base: al restaurar
-- una copia puede existir de antes.
do $$
begin
  if not exists (select from pg_roles where rolname = 'app') then
    create role app login;
  end if;
end $$;

grant usage on schema public to app;
