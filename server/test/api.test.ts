// Los dos teléfonos y alguien de afuera, contra un PostgreSQL y un Garage de verdad: los levanta test.sh.
import { afterAll, afterEach, beforeAll, beforeEach, expect, spyOn, test } from "bun:test";
import { S3Client, SQL } from "bun";
import { Elysia } from "elysia";
import { join } from "node:path";
import { api } from "../src/api.ts";
import type { Push, Result } from "../src/apns.ts";
import { env } from "../src/env.ts";
import { files } from "../src/files.ts";
import { migrate, setAppPassword } from "../src/migrate.ts";
import { type Notice, notifier } from "../src/notify.ts";

const PUBLIC = "https://casa.test";
const inside = env("TEST_FILES_ENDPOINT");
const access = { region: "garage", bucket: "dnw", accessKeyId: env("TEST_FILES_ACCESS_KEY"), secretAccessKey: env("TEST_FILES_SECRET_KEY") };
const storage = new S3Client({ ...access, endpoint: inside });

const url = env("TEST_DATABASE_URL");
const admin = new SQL(url);
let owner: SQL, database: SQL;
let notices: (Notice & { from: string })[] = [];

beforeAll(async () => {
  const name = `t${crypto.randomUUID().replaceAll("-", "")}`;
  await admin.unsafe(`create database ${name}`);
  const target = new URL(`/${name}`, url);
  owner = new SQL(target.href);
  await migrate(owner, join(import.meta.dir, "../migrations"));
  await setAppPassword(owner, "prueba");
  [target.username, target.password] = ["app", "prueba"];
  database = new SQL(target.href);
});
afterAll(() => Promise.all([admin.close(), owner.close(), database.close()]));

const random = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64");
const id = () => crypto.randomUUID() as string;

/** Cada servidor tiene su propio límite de intentos. */
const server = (maxSpaces = 1000) =>
  new Elysia()
    .use(files({ inside, publicURL: PUBLIC, bucket: "dnw" }))
    .use(api({ database, files: storage, links: new S3Client({ ...access, endpoint: PUBLIC }), notify: ({ user }, notice) => void notices.push({ from: user, ...notice }), maxSpaces }));
let app = server();
beforeEach(() => { app = server(); notices = []; });

async function call(token: string | undefined, method: string, path: string, body?: object) {
  const response = await app.handle(new Request(PUBLIC + path, {
    method,
    headers: { ...(token && { authorization: `Bearer ${token}` }), ...(body && { "content-type": "application/json" }) },
    body: body && JSON.stringify(body),
  }));
  const text = await response.text();
  return { status: response.status, body: (text.startsWith("{") ? JSON.parse(text) : text) as any };
}
const file = async (link: string, method = "GET", data?: string) => {
  const response = await app.handle(new Request(link, { method, body: data, headers: data ? { "content-length": String(data.length) } : {} }));
  return { status: response.status, text: await response.text() };
};

const phone = () => ({ device: id(), user: id(), token: random(), reader: random() });
type Phone = ReturnType<typeof phone> & { space: string };

async function create(): Promise<Phone> {
  const one = { ...phone(), space: id() };
  expect((await call(one.token, "POST", "/spaces", { space: one.space, user: one.user, device: one.device, reader: one.reader })).status).toBe(204);
  return one;
}
async function invite(from: Phone, key = "Y2xhdmU=") {
  const lookup = random();
  const { status, body } = await call(from.token, "POST", "/codes", { lookup, key });
  expect(status).toBe(200);
  expect(body.expiresAt - Date.now()).toBeWithin(9.9 * 60_000, 10.1 * 60_000);
  return lookup;
}
async function joining(lookup: string, two = phone()) {
  const { status, body } = await call(two.token, "POST", "/join", { lookup, user: two.user, device: two.device, reader: two.reader });
  return { status, body, phone: { ...two, ...(status === 200 && { space: body.space, user: body.user }) } as Phone };
}
async function pair() {
  const one = await create();
  const { phone: two } = await joining(await invite(one));
  notices = [];
  return [one, two] as const;
}
async function draw(from: Phone, content = "trazos") {
  const drawing = id();
  const { status, body } = await call(from.token, "POST", `/drawings/${drawing}`);
  expect(status).toBe(200);
  expect((await file(body.preview, "PUT", `vista ${content}`)).status).toBe(200);
  expect((await file(body.document, "PUT", content)).status).toBe(200);
  expect((await call(from.token, "POST", `/drawings/${drawing}/sent`)).status).toBe(204);
  return drawing;
}

test("uno crea el espacio, la otra persona entra con el código y recibe la clave", async () => {
  const one = await create();
  const { status, body, phone: two } = await joining(await invite(one));
  expect([status, body.key, two.space]).toEqual([200, "Y2xhdmU=", one.space]);
  expect(notices).toEqual([{ from: two.user, key: "joined" }]);

  expect((await call(one.token, "PUT", "/me", { profile: "dW5v" })).status).toBe(204);
  expect((await call(two.token, "PUT", "/me", { profile: "ZG9z" })).status).toBe(204);
  const { body: changes } = await call(one.token, "GET", "/changes?since=0");
  expect(changes.users).toEqual([{ id: one.user, profile: "dW5v" }, { id: two.user, profile: "ZG9z" }]);
  expect((await call(two.token, "GET", `/changes?since=${changes.rev}`)).body).toEqual({ rev: changes.rev, members: [one.user, two.user], users: [], drawings: [] });
});

test("el código sirve para un solo teléfono, que puede reintentar", async () => {
  const lookup = await invite(await create());
  const two = phone();
  const [first, again] = [await joining(lookup, two), await joining(lookup, two)];
  expect([first.status, again.status]).toEqual([200, 200]);
  expect(again.body).toEqual(first.body);
  expect((await joining(lookup)).status).toBe(404);
  expect(notices).toHaveLength(1);
});

test("seis teléfonos a la vez con el mismo código: entra uno", async () => {
  const lookup = await invite(await create());
  const results = await Promise.all(Array.from({ length: 6 }, () => joining(lookup)));
  expect(results.map((result) => result.status).sort()).toEqual([200, 404, 404, 404, 404, 404]);
});

test("el código vence y se borra, y pedir otro anula el anterior", async () => {
  const one = await create();
  const old = await invite(one);
  const lookup = await invite(one);
  expect((await joining(old)).status).toBe(404);
  await owner`update access_codes set expires_at = now() - interval '1 second' where space_id = ${one.space}`;
  expect((await joining(lookup)).status).toBe(404);
  await database`select forget_expired_codes()`;
  expect(await owner`select 1 from access_codes where space_id = ${one.space}`).toHaveLength(0);
});

test("con el servidor ocupado nadie más crea un espacio, pero reintentar el propio anda", async () => {
  const one = await create();
  app = server(1);
  const other = { ...phone(), space: id() };
  const body = ({ space, user, device, reader }: Phone) => ({ space, user, device, reader });
  expect(await call(other.token, "POST", "/spaces", body(other))).toEqual({ status: 403, body: { error: "server-taken" } });
  expect((await call(one.token, "POST", "/spaces", body(one))).status).toBe(204);
  expect((await call(other.token, "POST", "/spaces", body(one))).status).toBe(403);
});

test("un dibujo llega a la otra persona, una sola vez", async () => {
  const [one, two] = await pair();
  const drawing = id();
  const { body: up } = await call(one.token, "POST", `/drawings/${drawing}`);
  await file(up.preview, "PUT", "vista");
  expect(await call(one.token, "POST", `/drawings/${drawing}/sent`)).toEqual({ status: 409, body: { error: "incomplete" } });
  expect((await call(two.token, "GET", "/changes?since=0")).body.drawings).toEqual([]);
  expect((await call(two.reader, "GET", "/latest")).body).toEqual({ drawing: null });

  await file(up.document, "PUT", "trazos");
  const twice = [0, 1].map(() => call(one.token, "POST", `/drawings/${drawing}/sent`));
  expect((await Promise.all(twice)).map((answer) => answer.status)).toEqual([204, 204]);
  expect(notices).toEqual([{ from: one.user, key: "drawing", drawing }]);

  const { body: { drawing: latest } } = await call(two.reader, "GET", "/latest");
  expect([latest.id, latest.author, Math.abs(latest.sentAt - Date.now()) < 5000]).toEqual([drawing, one.user, true]);
  expect(await file(latest.preview)).toEqual({ status: 200, text: "vista" });
  expect(await file((await call(two.token, "GET", `/drawings/${drawing}`)).body.document)).toEqual({ status: 200, text: "trazos" });
  expect((await call(one.reader, "GET", "/latest")).body).toEqual({ drawing: null });
  expect((await call(two.token, "GET", "/changes?since=0")).body.drawings).toEqual([{ id: drawing, author: one.user, sentAt: latest.sentAt, loved: false }]);
});

test("los identificadores en mayúsculas, como los escribe Swift, son los mismos", async () => {
  const [one, two] = await pair();
  const drawing = id();
  const { body: up } = await call(one.token, "POST", `/drawings/${drawing.toUpperCase()}`);
  await Promise.all([file(up.preview, "PUT", "vista"), file(up.document, "PUT", "trazos")]);
  expect((await call(one.token, "POST", `/drawings/${drawing.toUpperCase()}/sent`)).status).toBe(204);
  const { body: { drawing: latest } } = await call(two.reader, "GET", "/latest");
  expect([latest.id, (await file(latest.preview)).text]).toEqual([drawing, "vista"]);

  const other = { ...phone(), space: id() };
  const body = { space: other.space.toUpperCase(), user: other.user.toUpperCase(), device: other.device.toUpperCase(), reader: other.reader };
  for (const _ of [1, 2]) expect((await call(other.token, "POST", "/spaces", body)).status).toBe(204);
});

test("me gusta: solo a los dibujos ajenos, avisa una vez y se puede sacar", async () => {
  const [one, two] = await pair();
  const drawing = await draw(one);
  notices = [];
  const love = (who: Phone, loved: boolean) => call(who.token, "PUT", `/drawings/${drawing}/love`, { loved });
  const loved = async () => (await call(one.token, "GET", "/changes?since=0")).body.drawings[0].loved;
  await love(one, true);
  expect(await loved()).toBe(false);
  await love(two, true);
  await love(two, true);
  expect(await loved()).toBe(true);
  expect(notices).toEqual([{ from: two.user, key: "loved", drawing }]);
  await love(two, false);
  expect(await loved()).toBe(false);
});

test("los archivos: sin firma, vencidos, con otra firma o para otra cosa, no", async () => {
  const [one, two] = await pair();
  const { body: links } = await call(two.token, "GET", `/drawings/${await draw(one)}`);
  expect((await file(links.preview.split("?")[0])).status).toBe(403);
  expect((await file(links.preview.replace("/preview?", "/document?"))).status).toBe(403);
  expect((await file(links.preview, "PUT", "otra cosa")).status).toBe(403);
  expect((await file(links.preview, "DELETE")).status).toBe(403);
  expect((await file(`${PUBLIC}/dnw/?list-type=2`)).status).toBe(403);
  const old = new S3Client({ ...access, endpoint: PUBLIC }).presign(new URL(links.preview).pathname.slice(5), { expiresIn: 1 });
  await Bun.sleep(2100);
  expect((await file(old)).status).toBeGreaterThanOrEqual(400);
});

test("alguien de afuera no lee ni toca nada", async () => {
  const [one, two] = await pair();
  const drawing = await draw(one);
  await call(one.token, "PUT", "/me", { profile: "dW5v", recovery: { proof: random(), key: "Y2xhdmU=" } });
  await call(two.token, "PUT", "/push", { alert: "ab".repeat(32) });
  const stranger = await create();
  const before = (await call(one.token, "GET", "/changes?since=0")).body;

  for (const token of [undefined, random(), stranger.token, stranger.reader]) {
    const known = token === stranger.token || token === stranger.reader;
    expect((await call(token, "GET", `/drawings/${drawing}`)).status).toBe(known ? 404 : 401);
    expect((await call(token, "GET", "/latest")).body).toEqual(known ? { drawing: null } : { error: "session" });
  }
  const { body: seen } = await call(stranger.token, "GET", "/changes?since=0");
  expect([seen.users.map((user: any) => user.id), seen.drawings]).toEqual([[stranger.user], []]);
  expect((await call(stranger.token, "POST", `/drawings/${drawing}`)).status).toBe(409);
  await call(stranger.token, "POST", `/drawings/${drawing}/sent`);
  await call(stranger.token, "PUT", `/drawings/${drawing}/love`, { loved: true });
  await call(stranger.token, "PUT", "/push", { alert: "ab".repeat(32) });
  expect((await call(one.token, "GET", "/changes?since=0")).body).toEqual(before);
  expect(await owner`select 1 from push_tokens where space_id = ${one.space}`).toHaveLength(1);
});

test("borrar la cuenta se lleva lo propio, deja lo de la otra persona y libera el lugar", async () => {
  const [one, two] = await pair();
  await call(one.token, "PUT", "/me", { profile: "dW5v", recovery: { proof: random(), key: "Y2xhdmU=" } });
  const [mine, theirs] = [await draw(one), await draw(two)];
  const unfinished = id();
  await file((await call(one.token, "POST", `/drawings/${unfinished}`)).body.preview, "PUT", "a medias");
  const before = (await call(two.token, "GET", "/changes?since=0")).body;

  expect((await call(one.reader, "DELETE", "/me")).status).toBe(403);
  expect((await call(one.token, "DELETE", "/me")).status).toBe(204);
  expect((await call(one.token, "GET", "/changes?since=0")).status).toBe(401);
  const after = (await call(two.token, "GET", `/changes?since=${before.rev}`)).body;
  expect(after).toEqual({ rev: before.rev + 1, members: [two.user], users: [], drawings: [] });
  expect((await call(two.token, "GET", "/changes?since=0")).body.drawings.map((row: any) => row.id)).toEqual([theirs]);
  const left = await storage.list({ prefix: `${one.space}/` });
  expect(left.contents?.map(({ key }) => key).sort()).toEqual([`${one.space}/${theirs}/document`, `${one.space}/${theirs}/preview`]);
  for (const table of ["users", "devices", "drawings"]) expect([table, (await owner`select 1 from ${owner(table)} where space_id = ${one.space}`).length]).toEqual([table, 1]);

  // Puede entrar alguien de nuevo, y al irse los dos no queda nada.
  const { status, phone: three } = await joining(await invite(two));
  expect([status, (await call(three.token, "GET", "/changes?since=0")).body.members]).toEqual([200, [three.user, two.user]]);
  for (const { token } of [two, three]) expect((await call(token, "DELETE", "/me")).status).toBe(204);
  expect(await owner`select 1 from spaces where id = ${one.space}`).toHaveLength(0);
  expect((await storage.list({ prefix: `${one.space}/` })).contents ?? []).toEqual([]);
  expect(mine).not.toBe(theirs);
});

/** Una conexión al lienzo compartido, y lo que le fue llegando. */
async function connect(token?: string) {
  if (!app.server) app.listen({ port: 0, hostname: "127.0.0.1" });
  const line = new WebSocket(`ws://127.0.0.1:${app.server!.port}/live`, { headers: token ? { authorization: `Bearer ${token}` } : {} } as any);
  line.binaryType = "arraybuffer";
  const got: any[] = [];
  let isOpen = true;
  line.onmessage = ({ data }) => got.push(typeof data === "string" ? JSON.parse(data) : Buffer.from(data).toString());
  line.onclose = () => { isOpen = false; };
  lines.push(line);
  return { got, send: (data: string | Buffer<ArrayBuffer>) => line.send(data), close: () => line.close(), get isOpen() { return isOpen; }, get isReady() { return line.readyState === WebSocket.OPEN; } };
}
let lines: WebSocket[] = [];
afterEach(async () => {
  lines.forEach((line) => line.close());
  lines = [];
  await app.server?.stop(true);
});
async function until(isDone: () => boolean) {
  for (let turn = 0; turn < 200 && !isDone(); turn++) await Bun.sleep(10);
  expect(isDone()).toBe(true);
}

test("lienzo en vivo: lo que manda uno le llega al otro y a nadie más", async () => {
  const [one, two] = await pair();
  const stranger = await create();
  const ana = await connect(one.token);
  await until(() => ana.got.length === 1);
  const { canvas } = ana.got[0];
  expect(ana.got[0]).toEqual({ canvas, partner: false });
  expect(notices).toEqual([{ from: one.user, key: "live" }]);
  const other = await connect(stranger.token);
  const beto = await connect(two.token);
  await until(() => ana.got.length === 2 && beto.got.length === 1 && other.got.length === 1);
  expect([ana.got[1], beto.got[0], other.got[0].partner]).toEqual([{ canvas, partner: true }, { canvas, partner: true }, false]);
  expect(other.got[0].canvas).not.toBe(canvas);

  const big = "x".repeat(3_000_000);
  ana.send(Buffer.from("trazo"));
  ana.send("esto no es del lienzo");
  ana.send(Buffer.from(big));
  await until(() => beto.got.length === 3);
  expect([beto.got[1], beto.got[2] === big]).toEqual(["trazo", true]);
  beto.close();
  await until(() => ana.got.length === 3);
  expect(ana.got[2]).toEqual({ canvas, partner: false });
  expect(other.got).toHaveLength(1);

  // Se cortó la red y vuelve a entrar antes de que el servidor lo note: vale la conexión nueva.
  const hung = await connect(two.token);
  await until(() => hung.got.length === 1);
  const back = await connect(two.token);
  await until(() => !hung.isOpen && back.got.length > 0);
  await Bun.sleep(50);
  ana.send(Buffer.from("otro"));
  await until(() => back.got.at(-1) === "otro");
  expect(ana.got.at(-1)).toEqual({ canvas, partner: true });

  // Volver a entrar enseguida no manda otro aviso.
  ana.close();
  await until(() => !ana.isOpen);
  const again = await connect(one.token);
  await until(() => again.got.length === 1);
  expect(notices.filter(({ from, key }) => from === one.user && key === "live")).toHaveLength(1);

  for (const token of [undefined, random(), one.reader]) {
    const refused = await connect(token);
    await until(() => !refused.isOpen);
    expect(refused.got).toEqual([]);
  }
});

test("lienzo en vivo: al mandarlo pasa a ser un dibujo, y los dos siguen en uno nuevo", async () => {
  const [one, two] = await pair();
  const [ana, beto] = [await connect(one.token), await connect(two.token)];
  await until(() => ana.got.length > 0 && beto.got.at(-1)?.partner === true);
  const { canvas } = beto.got[0];
  await draw(one); // uno común no lo cambia
  const { body } = await call(two.token, "POST", `/drawings/${canvas}`);
  await Promise.all([file(body.preview, "PUT", "vista"), file(body.document, "PUT", "trazos")]);
  // Si los dos lo mandan a la vez, queda uno.
  expect((await call(one.token, "POST", `/drawings/${canvas}`)).status).toBe(409);
  expect((await call(two.token, "POST", `/drawings/${canvas}/sent`)).status).toBe(204);
  await until(() => ana.got.at(-1).canvas !== canvas && beto.got.at(-1).canvas !== canvas);
  expect(ana.got.at(-1)).toEqual(beto.got.at(-1));
  expect((await call(one.token, "GET", "/changes?since=0")).body.drawings.at(-1).id).toBe(canvas);
});

test("lienzo en vivo: entrar desde otro teléfono o borrar la cuenta corta la conexión", async () => {
  const [one, two] = await pair();
  const [ana, beto] = [await connect(one.token), await connect(two.token)];
  await until(() => ana.isReady && beto.isReady && beto.got.length > 0);
  expect((await joining(await invite(one))).phone.user).toBe(two.user);
  await until(() => !beto.isOpen);
  expect((await call(one.token, "DELETE", "/me")).status).toBe(204);
  await until(() => !ana.isOpen);
});

test("la base misma no muestra ni deja tocar filas de otro espacio, aunque la consulta se olvide del filtro", async () => {
  const [one, two] = await pair();
  await draw(one);
  await call(two.token, "PUT", "/push", { alert: "cd".repeat(32) });
  await invite(one);
  const stranger = await create();
  const tables = (await owner`select relname from pg_class where relkind = 'r' and relnamespace = 'public'::regnamespace and relname <> 'migrations' order by 1`).map((row: any) => row.relname as string);
  expect(tables).toEqual(["access_codes", "devices", "drawings", "push_tokens", "spaces", "users"]);
  const count = (space: string | null, table: string, action = "select") => database.begin(async (tx) => {
    if (space) await tx`select set_config('app.space_id', ${space}, true)`;
    const column = table === "spaces" ? "id" : "space_id";
    return (await tx.unsafe(action === "delete" ? `delete from ${table} where ${column} = '${one.space}' returning 1` : `select 1 from ${table} where ${column} = '${one.space}'`)).length;
  });
  for (const table of tables) {
    expect([table, (await count(one.space, table)) > 0]).toEqual([table, true]); // con la tabla vacía, lo de abajo no probaría nada
    expect([table, await count(stranger.space, table), await count(null, table), await count(stranger.space, table, "delete")]).toEqual([table, 0, 0, 0]);
  }
});

test("el token de los widgets lee, pero no escribe", async () => {
  const [one] = await pair();
  const tries = [["GET", "/changes?since=0"], ["PUT", "/me", { profile: "dW5v" }], ["POST", "/codes", { lookup: random(), key: "YQ==" }], ["POST", `/drawings/${id()}`]] as const;
  for (const [method, path, body] of tries) expect([path, (await call(one.reader, method, path, body)).status]).toEqual([path, 403]);
  expect((await call(one.reader, "PUT", "/push", { widgets: "ef".repeat(40) })).status).toBe(204);
});

test("el token rota: se puede reintentar, y si reaparece uno viejo se cierra la sesión", async () => {
  const one = await create();
  const [second, third] = [random(), random()];
  const rotate = (from: string, next: string) => call(from, "POST", "/session", { next }).then((answer) => answer.status);
  const works = (token: string) => call(token, "GET", "/changes?since=0").then((answer) => answer.status === 200);

  expect([await rotate(one.token, second), await rotate(one.token, second)]).toEqual([204, 204]);
  expect([await works(second), await works(one.token), await works(one.reader)]).toEqual([true, true, false]); // el anterior vale un minuto más
  await owner`update devices set rotated_at = now() - interval '2 minutes' where id = ${one.device}`;
  expect([await works(second), await works(one.token)]).toEqual([true, false]);

  expect(await rotate(one.token, third)).toBe(401);
  expect([await works(second), await works(third), (await call(one.reader, "GET", "/latest")).status]).toEqual([false, false, 401]);
});

test("una sesión sin usar por 90 días vence", async () => {
  const one = await create();
  await owner`update devices set rotated_at = now() - interval '91 days' where id = ${one.device}`;
  expect((await call(one.token, "GET", "/changes?since=0")).status).toBe(401);
  expect((await call(one.token, "POST", "/session", { next: random() })).status).toBe(401);
});

test("con el código de recuperación se entra desde otro teléfono y se cierra el anterior", async () => {
  const one = await create();
  const proof = random();
  await call(one.token, "PUT", "/me", { profile: "dW5v", recovery: { proof, key: "ZW52dWVsdGE=" } });
  const next = phone();
  const recover = (with_: string) => call(next.token, "POST", "/recover", { proof: with_, device: next.device, reader: next.reader });
  expect((await recover(random())).status).toBe(404);
  expect(await recover(proof)).toEqual({ status: 200, body: { space: one.space, user: one.user, key: "ZW52dWVsdGE=" } });
  expect((await call(next.token, "GET", "/changes?since=0")).body.users).toEqual([{ id: one.user, profile: "dW5v" }]);
  expect((await call(one.token, "GET", "/changes?since=0")).status).toBe(401);
});

test("si la otra persona perdió todo, un código la deja entrar de nuevo como ella misma", async () => {
  const [one, two] = await pair();
  const { status, phone: again } = await joining(await invite(one));
  expect([status, again.user]).toEqual([200, two.user]);
  expect((await call(two.token, "GET", "/changes?since=0")).status).toBe(401);
  expect((await call(one.token, "GET", "/changes?since=0")).body.users).toHaveLength(2);
  expect(notices).toEqual([]);
});

test("a los 20 intentos en un minuto hay que esperar, pero la app sigue andando", async () => {
  const one = await create();
  app = server(1);
  const results = await Promise.all(Array.from({ length: 25 }, () => joining(random())));
  expect(results.filter((result) => result.status === 429).length).toBeGreaterThanOrEqual(5);
  expect((await call(one.token, "GET", "/changes?since=0")).status).toBe(200);
});

test("lo que no tiene la forma esperada se rechaza", async () => {
  const one = await create();
  const bad = [["GET", "/changes?since=-1"], ["GET", "/drawings/uno"], ["PUT", "/me", { profile: "no es base64!" }], ["PUT", "/push", { alert: "no es hexadecimal, y es largo de sobra" }], ["POST", "/codes", { lookup: "corto", key: "YQ==" }]] as const;
  for (const [method, path, body] of bad) expect([path, (await call(one.token, method, path, body)).status]).toEqual([path, 422]);
});

test("los avisos van solo a la otra persona, y los tokens muertos se borran", async () => {
  const [one, two] = await pair();
  const [mine, hers, widget] = ["11", "22", "33"].map((pair) => pair.repeat(32)) as [string, string, string];
  await call(one.token, "PUT", "/push", { alert: mine });
  await call(two.token, "PUT", "/push", { alert: hers, widgets: widget });
  const sent: Push[] = [];
  let answers: Result[] = [];
  const notify = notifier(database, async (push) => { sent.push(push); return answers.shift() ?? { ok: true }; }, [1, 1]);

  await notify(one, { key: "drawing", drawing: "d1" });
  expect(sent.map(({ token, type }) => [token, type]).sort()).toEqual([[hers, "alert"], [widget, "widgets"]]);
  expect(sent.find((push) => push.type === "alert")!.payload).toMatchObject({ aps: { "mutable-content": 1, alert: { "title-loc-key": "push.drawing.title" } }, key: "drawing", drawing: "d1" });

  sent.length = 0;
  await notify(two, { key: "loved", drawing: "d1" });
  expect(sent.map((push) => push.token)).toEqual([mine]);

  // Un corte se reintenta. Un token que Apple ya no reconoce se borra.
  sent.length = 0;
  answers = [{ ok: false, status: 503, reason: "Shutdown" }, { ok: true }];
  await notify(two, { key: "loved", drawing: "d1" });
  expect(sent).toHaveLength(2);
  answers = [{ ok: false, status: 410, reason: "Unregistered" }];
  await notify(two, { key: "loved", drawing: "d1" });
  sent.length = 0;
  await notify(two, { key: "loved", drawing: "d1" });
  expect(sent).toHaveLength(0);

  const log = spyOn(console, "error").mockImplementation(() => {});
  answers = [{ ok: false, status: 403, reason: "InvalidProviderToken" }, { ok: false, status: 403, reason: "InvalidProviderToken" }];
  await notify(one, { key: "drawing", drawing: "d2" });
  expect(log).toHaveBeenCalledTimes(2);
  log.mockRestore();
});
