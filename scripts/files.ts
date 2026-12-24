// Un depósito de archivos en memoria, para las pruebas en la Mac de GitHub, donde no hay Docker ni Garage.
// No revisa las firmas: eso lo prueba server/test contra Garage.
const files = new Map<string, Blob>();

Bun.serve({
  port: 3900,
  async fetch(request) {
    const { pathname } = new URL(request.url);
    if (request.method === "PUT") {
      files.set(pathname, await request.blob());
      return new Response();
    }
    if (request.method === "DELETE") {
      files.delete(pathname);
      return new Response(null, { status: 204 });
    }
    // Lo que pregunta /health: la lista del bucket.
    if (pathname.split("/").filter(Boolean).length < 2) {
      return new Response("<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>", { headers: { "content-type": "application/xml" } });
    }
    const file = files.get(pathname);
    return file ? new Response(request.method === "HEAD" ? null : file, { headers: { "content-length": `${file.size}` } }) : new Response(null, { status: 404 });
  },
});
