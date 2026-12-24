import { S3Client, SQL } from "bun";
import { Elysia } from "elysia";
import { api } from "./api.ts";
import { apns } from "./apns.ts";
import { env } from "./env.ts";
import { files } from "./files.ts";
import { health } from "./health.ts";
import { notifier } from "./notify.ts";

const inside = env("FILES_ENDPOINT");
const publicURL = env("PUBLIC_URL");
const bucket = env("FILES_BUCKET");
const access = { region: "garage", bucket, accessKeyId: env("FILES_ACCESS_KEY"), secretAccessKey: env("FILES_SECRET_KEY") };

const database = new SQL(env("DATABASE_URL"));
const storage = new S3Client({ ...access, endpoint: inside });
const notify = notifier(database, apns({
  key: Buffer.from(env("APNS_KEY_BASE64"), "base64").toString(),
  keyId: env("APNS_KEY_ID"),
  teamId: env("APNS_TEAM_ID"),
  bundleId: env("APP_BUNDLE_ID"),
}));

const { server } = new Elysia({
  serve: { maxRequestBodySize: 32 * 1024 * 1024 },
  // Un teléfono que se quedó sin red deja de figurar a los 30 segundos. Y si uno no llega a recibir, mejor cortar: al volver
  // a conectarse se manda todo de nuevo, y así no le falta nada.
  websocket: { idleTimeout: 30, closeOnBackpressureLimit: true },
})
  .use(health({ database: () => database`select 1`, files: () => storage.list({ maxKeys: 1 }) }))
  .use(files({ inside, publicURL, bucket }))
  .use(api({
    database,
    files: storage,
    links: new S3Client({ ...access, endpoint: publicURL }),
    notify,
    maxSpaces: Number(env("MAX_SPACES")),
  }))
  .listen(3000);

setInterval(() => database`select forget_expired_codes()`.catch(console.error), 60_000);

console.log(`Servidor en el puerto ${server?.port}.`);
