// Se pierde todo y se restaura, contra un PostgreSQL y un Garage de verdad: los levanta test.sh.
import { afterAll, beforeEach, expect, spyOn, test } from "bun:test";
import { S3Client, SQL } from "bun";
import { mkdtemp, readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { backUp, backupKey, restore } from "../src/backup.ts";
import { env } from "../src/env.ts";
import { migrate } from "../src/migrate.ts";

const files = new S3Client({
  region: "garage", bucket: "dnw", endpoint: env("TEST_FILES_ENDPOINT"),
  accessKeyId: env("TEST_FILES_ACCESS_KEY"), secretAccessKey: env("TEST_FILES_SECRET_KEY"),
});
const url = env("TEST_DATABASE_URL");
const opened: SQL[] = [new SQL(url)];
afterAll(() => Promise.all(opened.map((database) => database.close())));

async function emptyServer() {
  const name = `t${crypto.randomUUID().replaceAll("-", "")}`;
  await opened[0]!.unsafe(`create database ${name}`);
  const database = new SQL(new URL(`/${name}`, url).href);
  opened.push(database);
  await migrate(database, join(import.meta.dir, "../migrations"));
  return database;
}
const newKey = () => backupKey(Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64"));
const everything = async (database: SQL) =>
  Promise.all(["spaces", "users", "devices", "push_tokens", "access_codes", "drawings"].map((name) => database`select t::text from ${database(name)} t order by 1`));

let database: SQL, directory: string, key: CryptoKey, space: string, drawing: string;
beforeEach(async () => {
  [database, directory, key] = [await emptyServer(), await mkdtemp(join(tmpdir(), "copias-")), await newKey()];
  const [user, device] = [crypto.randomUUID(), crypto.randomUUID()];
  [space, drawing] = [crypto.randomUUID(), crypto.randomUUID()];
  await database`insert into spaces (id) values (${space})`;
  await database`insert into users (id, space_id, slot, profile, rev) values (${user}, ${space}, 1, ${Buffer.from([0, 255, 92, 39])}, 0)`;
  await database`insert into devices (id, space_id, user_id, token_hash, reader_hash) values (${device}, ${space}, ${user}, ${Buffer.from("uno")}, ${Buffer.from("dos")})`;
  await database`insert into push_tokens values (${device}, ${space}, 'alert', 'abc')`;
  await database`insert into drawings (id, space_id, author_id, sent_at, rev) values (${drawing}, ${space}, ${user}, now(), 0)`;
  // Uno que no terminó de subir: no tiene archivos y no tiene que molestar.
  await database`insert into drawings (id, space_id, author_id, rev) values (${crypto.randomUUID()}, ${space}, ${user}, 0)`;
  await Promise.all([files.write(`${space}/${drawing}/preview`, "vista"), files.write(`${space}/${drawing}/document`, "trazos")]);
});
const lose = () => Promise.all(["preview", "document"].map((piece) => files.delete(`${space}/${drawing}/${piece}`)));

test("se pierde todo, y la copia deja otro servidor igual al que era", async () => {
  const before = await everything(database);
  await backUp({ database, files, directory, key });
  await lose();
  const other = await emptyServer();
  await restore({ database: other, files, directory, key });

  expect(await everything(other)).toEqual(before);
  expect(before.map((rows) => rows.length)).toEqual([1, 1, 1, 1, 0, 2]);
  expect(await files.file(`${space}/${drawing}/preview`).text()).toBe("vista");
  expect(await files.file(`${space}/${drawing}/document`).text()).toBe("trazos");
  // Los teléfonos siguen desde donde estaban: el próximo cambio es el siguiente.
  const [{ rev }] = await other`select rev::int from spaces`;
  expect((await other`update drawings set loved_at = now() where id = ${drawing} returning rev::int`)[0].rev).toBe(rev + 1);
});

test("la base queda ilegible sin la clave, y una copia tocada o cambiada de día no se abre", async () => {
  await backUp({ database, files, directory, key });
  const [name] = (await readdir(directory)).filter((name) => name.endsWith(".base"));
  const data = await Bun.file(join(directory, name!)).bytes();
  for (const text of [space, "profile", "spaces"]) expect(Buffer.from(data).includes(text)).toBe(false);

  const other = await emptyServer();
  const fails = (options: { key?: CryptoKey; day?: string }) =>
    expect(restore({ database: other, files, directory, key: options.key ?? key }, options.day)).rejects.toThrow("No se pudo abrir");
  await fails({ key: await newKey() });
  await Bun.write(join(directory, "2020-01-01.base"), data);
  await fails({ day: "2020-01-01" });
  data[40]! ^= 1;
  await Bun.write(join(directory, name!), data);
  await fails({});
  expect((await everything(other)).flat()).toEqual([]);
});

test("no pisa nada: ni un servidor con datos, ni la copia de hoy con una base vacía", async () => {
  await backUp({ database, files, directory, key });
  await expect(restore({ database, files, directory, key })).rejects.toThrow("ya tiene datos");
  const other = await emptyServer();
  await backUp({ database: other, files, directory, key });
  await restore({ database: other, files, directory, key });
  expect(await everything(other)).toEqual(await everything(database));
});

test("lo borrado desaparece de las copias a los 30 días, y ni un día antes", async () => {
  const start = Date.parse("2024-03-01T12:00:00Z");
  const copies = async () => (await readdir(directory, { recursive: true })).filter((name) => /\.base$|preview$|document$/.test(name)).length;
  await backUp({ database, files, directory, key }, start);
  expect(await copies()).toBe(3);
  await database`delete from spaces`;
  await backUp({ database, files, directory, key }, start + 30 * 86_400_000);
  expect(await copies()).toBe(3);
  await backUp({ database, files, directory, key }, start + 31 * 86_400_000);
  expect(await copies()).toBe(0);
});

test("si falta un archivo, avisa y copia el resto", async () => {
  const log = spyOn(console, "error").mockImplementation(() => {});
  await files.delete(`${space}/${drawing}/preview`);
  await backUp({ database, files, directory, key });
  expect(log).toHaveBeenCalledWith(`Falta en el servidor: ${space}/${drawing}/preview`);
  const other = await emptyServer();
  await restore({ database: other, files, directory, key });
  expect(await everything(other)).toEqual(await everything(database));
  log.mockRestore();
});
