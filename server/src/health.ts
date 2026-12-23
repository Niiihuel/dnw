import { Elysia } from "elysia";

/** Cada dependencia se comprueba por separado, para saber cuál falló sin abrir los logs. */
export const health = (checks: Record<string, () => PromiseLike<unknown>>, timeout = 3000) =>
  new Elysia().get("/health", async ({ status }) => {
    const names = Object.keys(checks);
    const results = await Promise.allSettled(names.map((name) => within(timeout, async () => checks[name]!())));
    results.forEach((result, i) => result.status === "rejected" && console.error(`Falla ${names[i]}:`, result.reason));
    const health = Object.fromEntries(names.map((name, i) => [name, results[i]!.status === "fulfilled"]));
    return status(Object.values(health).every(Boolean) ? 200 : 503, health);
  });

/** Una dependencia apagada puede no contestar nunca: sin este límite, la respuesta tampoco sale. */
const within = (ms: number, work: () => Promise<unknown>) =>
  Promise.race([work(), Bun.sleep(ms).then(() => Promise.reject(new Error(`no respondió en ${ms} ms`)))]);
