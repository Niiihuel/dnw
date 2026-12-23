// Contra un PostgreSQL de verdad: lo levanta test.sh.
import { afterAll, beforeEach, expect, test } from "bun:test";
import { SQL } from "bun";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { migrate, setAppPassword } from "../src/migrate.ts";
import { env } from "../src/env.ts";

const url = env("TEST_DATABASE_URL");
const admin = new SQL(url);
const directory = mkdtempSync(join(tmpdir(), "dnw-migraciones-"));
const file = (name: string, text: string) => writeFileSync(join(directory, name), text);
let database: SQL;
let name: string;

beforeEach(async () => {
  await database?.close();
  name = `t${crypto.randomUUID().replaceAll("-", "")}`;
  await admin.unsafe(`create database ${name}`);
  database = new SQL(new URL(`/${name}`, url).href);
  rmSync(directory, { recursive: true });
  mkdirSync(directory);
});
afterAll(async () => {
  await database.close();
  await admin.close();
  rmSync(directory, { recursive: true });
});

const tables = async () =>
  (await database`select tablename from pg_tables where schemaname = 'public' order by 1`).map((row: { tablename: string }) => row.tablename);

test("aplica en orden y una sola vez", async () => {
  file("0002_b.sql", "alter table a add column y int; create table b (x int);");
  file("0001_a.sql", "create table a (x int);");
  file("notas.txt", "esto no es SQL");
  expect(await migrate(database, directory)).toEqual(["0001_a.sql", "0002_b.sql"]);
  expect(await migrate(database, directory)).toEqual([]);
  file("0003_c.sql", "create table c (x int);");
  expect(await migrate(database, directory)).toEqual(["0003_c.sql"]);
  expect(await tables()).toEqual(["a", "b", "c", "migrations"]);
});

test("si una falla, no queda ninguna a medias", async () => {
  file("0001_a.sql", "create table a (x int);");
  file("0002_b.sql", "create table b (x int); select esto_no_existe();");
  await expect(migrate(database, directory)).rejects.toThrow("esto_no_existe");
  expect(await tables()).toEqual([]);
});

test("dos a la vez no chocan", async () => {
  file("0001_a.sql", "select pg_sleep(0.3); create table a (x int);");
  const other = new SQL(new URL(`/${name}`, url).href);
  const applied = await Promise.all([migrate(database, directory), migrate(other, directory)]);
  await other.close();
  expect(applied.flat()).toEqual(["0001_a.sql"]);
});

test("el servidor entra con un rol sin privilegios, y su contraseña se puede cambiar", async () => {
  await migrate(database, join(import.meta.dir, "../migrations"));
  const asApp = async (password: string, query: string) => {
    const target = new URL(`/${name}`, url);
    [target.username, target.password] = ["app", encodeURIComponent(password)];
    const app = new SQL(target.href, { max: 1 });
    try {
      return await app.unsafe(query);
    } finally {
      await app.close();
    }
  };
  await setAppPassword(database, "una'comilla");
  const [role] = await asApp("una'comilla", "select rolsuper, rolbypassrls, rolcreatedb, rolcreaterole from pg_roles where rolname = current_user");
  expect(role).toEqual({ rolsuper: false, rolbypassrls: false, rolcreatedb: false, rolcreaterole: false });
  await expect(asApp("una'comilla", "create table x (y int)")).rejects.toThrow("permission denied");
  await expect(asApp("una'comilla", "select * from migrations")).rejects.toThrow("permission denied");

  await setAppPassword(database, "otra");
  expect(await asApp("otra", "select 1 as uno")).toEqual([{ uno: 1 }] as never);
  await expect(asApp("una'comilla", "select 1")).rejects.toThrow("password authentication failed");
});
