// Aplica, en orden y una sola vez, los archivos de /migrations.
// Corre como dueño de la base. El servidor entra después con el rol "app", que no es dueño de nada.
import { SQL } from "bun";
import { readdir } from "node:fs/promises";
import { env } from "./env.ts";

/** Todo en una transacción: o entran todas las pendientes, o no cambia nada. */
export function migrate(database: SQL, directory: string): Promise<string[]> {
  return database.begin(async (tx) => {
    await tx`select pg_advisory_xact_lock(hashtext('migrations'))`; // si corren dos a la vez, la segunda espera
    await tx`create table if not exists migrations (name text primary key, applied_at timestamptz not null default now())`;
    const applied = new Set((await tx`select name from migrations`).map((row: { name: string }) => row.name));
    const pending = (await readdir(directory)).filter((name) => name.endsWith(".sql") && !applied.has(name)).sort();
    for (const name of pending) {
      await tx.file(`${directory}/${name}`);
      await tx`insert into migrations (name) values (${name})`;
    }
    return pending;
  });
}

/** Deja la contraseña del rol "app" igual a la del entorno, así cambiarla es editar .env y reiniciar. */
export async function setAppPassword(database: SQL, password: string) {
  const [row] = await database`select format('alter role app password %L', ${password}::text) as statement`;
  await database.unsafe(row.statement);
}

if (import.meta.main) {
  const database = new SQL(env("DATABASE_URL"));
  const applied = await migrate(database, `${import.meta.dir}/../migrations`);
  await setAppPassword(database, env("DB_APP_PASSWORD"));
  await database.close();
  console.log(applied.length ? `Migraciones aplicadas: ${applied.join(", ")}` : "La base ya estaba al día.");
}
