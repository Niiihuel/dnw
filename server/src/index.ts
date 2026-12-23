import { S3Client, SQL } from "bun";
import { app } from "./app.ts";
import { env } from "./env.ts";

const database = new SQL(env("DATABASE_URL"));
const files = new S3Client({
  endpoint: env("FILES_ENDPOINT"),
  region: "garage",
  bucket: env("FILES_BUCKET"),
  accessKeyId: env("FILES_ACCESS_KEY"),
  secretAccessKey: env("FILES_SECRET_KEY"),
});

const server = app({
  database: () => database`select 1`,
  files: () => files.list({ maxKeys: 1 }),
}).listen(3000);

console.log(`Servidor en el puerto ${server.server?.port}.`);
