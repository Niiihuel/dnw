import { Elysia } from "elysia";

/**
 * Pasa a Garage los pedidos con dirección firmada, así el servidor expone un solo puerto. Garage valida la firma, que
 * incluye el nombre público del servidor, y rechaza todo lo demás.
 */
export const files = ({ inside, publicURL, bucket }: { inside: string; publicURL: string; bucket: string }) =>
  new Elysia().all(`/${bucket}/*`, ({ request }) => {
    const { pathname, search } = new URL(request.url);
    const headers = new Headers({ host: new URL(publicURL).host });
    for (const name of ["content-length", "content-type", "range"]) {
      const value = request.headers.get(name);
      if (value) headers.set(name, value);
    }
    return fetch(inside + pathname + search, { method: request.method, headers, body: request.body });
  }, { parse: "none" });
