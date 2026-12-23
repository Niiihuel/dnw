// Las copias de seguridad.
//
//   bun src/backup.ts                   una ahora y después una por día
//   bun src/backup.ts restore [<día>]   en un servidor vacío, deja todo como estaba ese día; si no se dice cuál, el último
//
// Los archivos ya salieron cifrados de los teléfonos: se copian como están. Las filas de la base se cifran acá.
import { Glob, S3Client, SQL } from "bun";
import { mkdir, readdir, rename, rm } from "node:fs/promises";
import { env } from "./env.ts";

/** Cuántos días se guarda cada copia. Es también lo que tarda en desaparecer de las copias algo que se borró. */
const DAYS = 30;

type Place = { database: SQL; files: S3Client; directory: string; key: CryptoKey };
/** Las filas de cada tabla, tal como las escribe PostgreSQL en JSON. */
type Tables = Record<"spaces" | "drawings" | "migrations" | (string & {}), Record<string, unknown>[]>;

/** Todas las tablas en un mismo instante, aunque el servidor siga andando. */
const read = (database: SQL) =>
  database.begin("isolation level repeatable read read only", async (tx) => {
    const tables = {} as Tables;
    for (const { name } of await tx`select tablename as name from pg_tables where schemaname = 'public' order by 1`) {
      [{ rows: tables[name] }] = await tx`select coalesce(json_agg(t), '[]') as rows from ${tx(name)} t`;
    }
    return tables;
  }) as Promise<Tables>;

/** Dónde están, en el bucket y en la copia, los archivos de los dibujos que terminaron de subir. */
const paths = ({ drawings }: Tables) =>
  drawings.filter((row) => row.sent_at).flatMap((row) => ["preview", "document"].map((piece) => `${row.space_id}/${row.id}/${piece}`));

const days = async (directory: string) => (await readdir(directory)).filter((name) => name.endsWith(".base")).map((name) => name.slice(0, -5)).sort();
const isoDay = (time: number) => new Date(time).toISOString().slice(0, 10);

/** El día va firmado: una copia no se puede hacer pasar por la de otro. */
const algorithm = (day: string, iv: Uint8Array) => ({ name: "AES-GCM", iv, additionalData: Buffer.from(day) });

async function seal(tables: Tables, day: string, key: CryptoKey) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  return Buffer.concat([iv, Buffer.from(await crypto.subtle.encrypt(algorithm(day, iv), key, Bun.gzipSync(JSON.stringify(tables))))]);
}

async function open(directory: string, day: string, key: CryptoKey): Promise<Tables> {
  const data = await Bun.file(`${directory}/${day}.base`).bytes();
  const plain = await crypto.subtle.decrypt(algorithm(day, data.subarray(0, 12)), key, data.subarray(12))
    .catch(() => { throw new Error(`No se pudo abrir la copia del ${day}: está dañada o BACKUP_KEY no es la misma.`); });
  return JSON.parse(Buffer.from(Bun.gunzipSync(new Uint8Array(plain))).toString());
}

/** Con otro nombre hasta que esté entero: un corte no deja una copia por la mitad. */
async function keep(path: string, data: Uint8Array) {
  await Bun.write(`${path}.part`, data);
  await rename(`${path}.part`, path);
}

export async function backUp({ database, files, directory, key }: Place, now = Date.now()) {
  await mkdir(`${directory}/archivos`, { recursive: true });
  const [today, tables] = [isoDay(now), await read(database)];
  // Un servidor vacío no pisa la copia de hoy: es justo cuando hace falta.
  if (tables.spaces.length) await keep(`${directory}/${today}.base`, await seal(tables, today, key));

  // Un archivo nunca cambia después de subir: alcanza con traer los que faltan.
  for (const path of paths(tables)) {
    const copy = `${directory}/archivos/${path}`;
    if (await Bun.file(copy).exists()) continue;
    const file = files.file(path);
    if (await file.exists()) await keep(copy, await file.bytes()); else console.error(`Falta en el servidor: ${path}`);
  }

  // Lo que ya no está en ninguna copia vigente se borra.
  const used = new Set(paths(tables));
  for (const day of await days(directory)) {
    if (day < isoDay(now - DAYS * 86_400_000)) await rm(`${directory}/${day}.base`);
    else for (const path of paths(await open(directory, day, key))) used.add(path);
  }
  for (const path of await Array.fromAsync(new Glob("**").scan(`${directory}/archivos`))) {
    if (!used.has(path)) await rm(`${directory}/archivos/${path}`);
  }
}

export async function restore({ database, files, directory, key }: Place, day?: string) {
  day ??= (await days(directory)).at(-1);
  if (!day) throw new Error(`No hay ninguna copia en ${directory}.`);
  const [saved, current] = [await open(directory, day, key), await read(database)];
  if (current.spaces.length) throw new Error("Este servidor ya tiene datos: una copia se restaura en uno vacío.");
  const [from, to] = [saved, current].map(({ migrations }) => migrations.map(({ name }) => name).sort().join(", "));
  if (from !== to) throw new Error(`La copia es de otra versión del servidor. Tiene ${from}; este, ${to}.`);

  for (const path of paths(saved)) {
    const copy = Bun.file(`${directory}/archivos/${path}`);
    if (await copy.exists()) await files.write(path, copy); else console.error(`Falta en la copia: ${path}`);
  }
  await database.begin(async (tx) => {
    // Sin triggers, solo en esta transacción: cada fila vuelve con el rev que ya vieron los teléfonos.
    await tx`set local session_replication_role = replica`;
    for (const [name, rows] of Object.entries(saved)) {
      if (name === "migrations") continue;
      await tx`insert into ${tx(name)} select * from json_populate_recordset(null::${tx(name)}, ${JSON.stringify(rows)}::text::json)`;
    }
  });
  return day;
}

export const backupKey = (base64: string) => crypto.subtle.importKey("raw", Buffer.from(base64, "base64"), "AES-GCM", false, ["encrypt", "decrypt"]);

if (import.meta.main) {
  const [action, day] = process.argv.slice(2);
  const place: Place = {
    database: new SQL(env("DATABASE_URL")),
    files: new S3Client({
      region: "garage", endpoint: env("FILES_ENDPOINT"), bucket: env("FILES_BUCKET"),
      accessKeyId: env("FILES_ACCESS_KEY"), secretAccessKey: env("FILES_SECRET_KEY"),
    }),
    directory: env("BACKUP_DIRECTORY"),
    key: await backupKey(env("BACKUP_KEY")),
  };
  if (action === "restore") {
    console.log(`Listo: el servidor quedó como el ${await restore(place, day)}.`);
    await place.database.close();
  } else if (action) {
    throw new Error("Uso: bun src/backup.ts [restore [<día>]]");
  } else {
    // Si algo falla se corta, y Docker lo vuelve a arrancar: en `docker compose ps` se nota.
    for (;;) {
      await backUp(place);
      console.log(`Copia del ${isoDay(Date.now())} lista.`);
      await Bun.sleep(86_400_000);
    }
  }
}
