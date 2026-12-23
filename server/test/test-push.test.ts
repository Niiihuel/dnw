import { expect, test } from "bun:test";
import { isCode, pushes } from "../src/test-push.ts";

test("sin widget sale un aviso; con widget, también su push", () => {
  expect(pushes("aa11", 5, false).map(({ token, type }) => [token, type])).toEqual([["aa11", "alert"]]);
  expect(pushes("aa11.bb22", 5, false).map(({ token, type }) => [token, type])).toEqual([["aa11", "alert"], ["bb22", "widgets"]]);
});

test("el aviso pasa por la extensión y lleva la hora de envío", () => {
  expect(pushes("aa11", 1234, false)[0]!.payload).toMatchObject({ aps: { "mutable-content": 1, sound: "default" }, sentAt: 1234 });
});

test("en la medición no suena y cada aviso reemplaza al anterior", () => {
  const [push] = pushes("aa11", 5, true);
  expect(push!.collapseId).toBe("prueba");
  expect(push!.payload).toMatchObject({ aps: { "interruption-level": "passive" } });
  expect(push!.payload).not.toHaveProperty("aps.sound");
});

test("reconoce un código mal copiado", () => {
  for (const code of ["aa11", "AA11.bb22"]) expect(isCode(code)).toBe(true);
  for (const code of ["", "hola", "aa11.", "aa11 bb22", "aa11/../x"]) expect(isCode(code)).toBe(false);
});
