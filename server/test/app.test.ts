import { expect, mock, spyOn, test } from "bun:test";
import { app } from "../src/app.ts";

const health = async (...options: Parameters<typeof app>) => {
  const response = await app(...options).handle(new Request("http://localhost/health"));
  return [response.status, await response.json()];
};

test("con todo en marcha responde 200", async () => {
  expect(await health({ database: async () => 1, files: async () => 1 })).toEqual([200, { database: true, files: true }]);
});

test("si algo falla responde 503, dice qué y no muestra el error", async () => {
  const log = spyOn(console, "error").mockImplementation(mock());
  const files = () => { throw new Error("contraseña secreta"); };
  expect(await health({ database: async () => 1, files })).toEqual([503, { database: true, files: false }]);
  expect(log).toHaveBeenCalledTimes(1);
  log.mockRestore();
});

test("si algo no contesta nunca, no se queda esperando", async () => {
  const log = spyOn(console, "error").mockImplementation(mock());
  expect(await health({ database: async () => 1, files: () => new Promise(() => {}) }, 20)).toEqual([503, { database: true, files: false }]);
  log.mockRestore();
});
