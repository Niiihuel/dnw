// Un Apple de mentira, por HTTP/2 y TLS, que guarda lo que recibe.
import { afterAll, afterEach, beforeAll, expect, setSystemTime, test } from "bun:test";
import http2 from "node:http2";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { apns } from "../src/apns.ts";

type Seen = { path: string; headers: http2.IncomingHttpHeaders; body: string };
let seen: Seen[] = [];
let reply = { status: 200, body: "" };
let server: http2.Http2SecureServer;
let send: ReturnType<typeof apns>;
let verifyKey: CryptoKey;

beforeAll(async () => {
  const dir = mkdtempSync(join(tmpdir(), "dnw-apns-"));
  const [key, cert] = [join(dir, "key.pem"), join(dir, "cert.pem")];
  const made = Bun.spawnSync(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
    "-keyout", key, "-out", cert, "-days", "1", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost"]);
  expect(made.exitCode).toBe(0);
  const ca = readFileSync(cert, "utf8");
  server = http2.createSecureServer({ key: readFileSync(key), cert: ca });
  rmSync(dir, { recursive: true });

  server.on("stream", (stream: http2.ServerHttp2Stream, headers) => {
    let body = "";
    stream.on("data", (chunk) => (body += chunk));
    stream.on("end", () => {
      seen.push({ path: headers[":path"]!, headers, body });
      stream.respond({ ":status": reply.status });
      stream.end(reply.body);
    });
  });
  await new Promise<void>((ready) => server.listen(0, ready));

  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  verifyKey = pair.publicKey;
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
  send = apns({
    key: `-----BEGIN PRIVATE KEY-----\n${der.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`,
    keyId: "CLAVE12345",
    teamId: "EQUIPO1234",
    bundleId: "com.example.app",
    host: `https://localhost:${(server.address() as { port: number }).port}`,
    tls: { ca },
  });
});

afterEach(() => {
  seen = [];
  reply = { status: 200, body: "" };
  setSystemTime();
});
afterAll(() => void server.close());

test("un aviso normal va al tema de la app", async () => {
  expect(await send({ token: "abc123", type: "alert", payload: { aps: { alert: "hola" } }, collapseId: "x", expiresAt: 1_800_000_000_999 })).toEqual({ ok: true });
  expect(seen).toHaveLength(1);
  expect(seen[0]!.path).toBe("/3/device/abc123");
  expect(seen[0]!.headers).toMatchObject({ ":method": "POST", "apns-push-type": "alert", "apns-topic": "com.example.app", "apns-collapse-id": "x", "apns-expiration": "1800000000" });
  expect(JSON.parse(seen[0]!.body)).toEqual({ aps: { alert: "hola" } });
});

test("un push de widgets va a su propio tema", async () => {
  await send({ token: "abc123", type: "widgets", payload: { aps: { "content-changed": true } } });
  expect(seen[0]!.headers).toMatchObject({ "apns-push-type": "widgets", "apns-topic": "com.example.app.push-type.widgets" });
  expect(seen[0]!.headers).not.toHaveProperty("apns-collapse-id");
});

test("la firma se puede verificar con la clave pública", async () => {
  await send({ token: "a", type: "alert", payload: {} });
  const [header, claims, signature] = seen[0]!.headers.authorization!.replace("bearer ", "").split(".") as [string, string, string];
  const read = (part: string) => JSON.parse(Buffer.from(part, "base64url").toString());
  expect(read(header)).toEqual({ alg: "ES256", kid: "CLAVE12345" });
  expect(read(claims)).toEqual({ iss: "EQUIPO1234", iat: expect.any(Number) });
  const valid = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, verifyKey, Buffer.from(signature, "base64url"), Buffer.from(`${header}.${claims}`));
  expect(valid).toBe(true);
});

test("varios envíos a la vez comparten el token, y se renueva antes de la hora", async () => {
  const tokens = () => new Set(seen.map((request) => request.headers.authorization));
  setSystemTime(Date.now() + 2 * 3600_000); // vence el que dejaron las pruebas anteriores
  await Promise.all(Array.from({ length: 10 }, () => send({ token: "a", type: "alert", payload: {} })));
  expect(seen).toHaveLength(10);
  expect(tokens().size).toBe(1);

  setSystemTime(Date.now() + 49 * 60_000);
  await send({ token: "a", type: "alert", payload: {} });
  expect(tokens().size).toBe(1);

  setSystemTime(Date.now() + 2 * 60_000);
  await send({ token: "a", type: "alert", payload: {} });
  expect(tokens().size).toBe(2);
});

test("si Apple rechaza, devuelve el motivo", async () => {
  reply = { status: 410, body: JSON.stringify({ reason: "Unregistered", timestamp: 1 }) };
  expect(await send({ token: "a", type: "alert", payload: {} })).toEqual({ ok: false, status: 410, reason: "Unregistered" });
});
