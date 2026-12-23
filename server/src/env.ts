/** Lee una variable obligatoria. Si falta, el proceso no arranca: mejor eso que fallar más tarde. */
export function env(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`Falta la variable de entorno ${name}.`);
  return value;
}
