# dnw

App de iPhone para dos personas, con servidor propio. Está en desarrollo.

| Carpeta | Qué hay |
|---|---|
| `ios/App` | La app |
| `ios/Widgets` | Los widgets |
| `ios/NotificationService` | Procesa cada aviso antes de que se muestre |
| `ios/Packages/CoreKit` | El espacio, el cifrado y la cola de envíos |
| `ios/Packages/DrawingKit` | El formato de los dibujos, el lienzo y la repetición |
| `ios/Packages/DesignKit` | Colores, letra, ilustraciones y la tarjeta del widget |
| `ios/UITests` | Recorre la app en el simulador y saca capturas |
| `server` | Bun, Elysia, PostgreSQL y Garage (archivos) |
| `scripts` | Pruebas, proyecto de Xcode y firma |

Necesita iOS 26. No hace falta una Mac: compila, firma y sube a TestFlight desde GitHub Actions.

## Probar el código

```sh
cd server && bun install && bun run check && bun run test    # servidor (necesita Docker)
bash scripts/test-restore.sh                                 # levantar todo, perderlo y volver desde la copia
python3 -m unittest discover -s scripts                      # firma
bash scripts/test-client.sh                                  # dos teléfonos contra el servidor, en Linux (necesita Docker)
```

La app se compila en cada push mientras el repo es público. Con el repo privado, los minutos de Mac descuentan del plan de GitHub y se compila a mano, en **Actions → CI → Run workflow**. Las capturas del simulador quedan en la corrida.

## Qué ve el servidor

Los nombres, las caras, las fechas y los dibujos se cifran en el teléfono con una clave que el servidor no tiene. Lo que sí sabe: que hay dos personas, cuándo se manda cada dibujo, cuánto pesa, si gustó y cuándo están los dos en la hoja compartida. Lo que se dibuja ahí pasa de un teléfono al otro, cifrado, y no se guarda.

En "Mitad y mitad", el lado que todavía no se puede ver lo tapa la app, no el servidor.

La clave pasa de un teléfono al otro envuelta con el código de 8 símbolos, que vence a los 10 minutos y se usa una sola vez. Para volver a entrar hay una llave de 24 símbolos, que cada uno guarda.

Borrar la cuenta saca el perfil y los dibujos de esa persona del servidor y del otro teléfono. En las copias de seguridad quedan hasta 30 días, cifrados.

## Puesta en marcha

### 1. Cuenta de Apple y GitHub (una sola vez)

1. En [Identifiers](https://developer.apple.com/account/resources/identifiers/list/applicationGroup), registrá el App Group `group.io.github.niiihuel.dnw`.
2. En GitHub, **Settings → Secrets and variables → Actions**, cargá estos secretos:

   | Secreto | Qué es |
   |---|---|
   | `APPLE_TEAM_ID` | Los 10 caracteres del equipo |
   | `IOS_DISTRIBUTION_P12_BASE64` | El certificado de distribución: `base64 -w0 certificado.p12` |
   | `IOS_DISTRIBUTION_P12_PASSWORD` | Su contraseña |
   | `APP_STORE_CONNECT_KEY_ID` y `APP_STORE_CONNECT_ISSUER_ID` | De la clave de API de App Store Connect |
   | `APP_STORE_CONNECT_PRIVATE_KEY_BASE64` | El archivo de esa clave: `base64 -w0 AuthKey_….p8` |
   | `DNW_SERVER` | La dirección `https` del servidor (paso 2) |

3. Corré **Actions → TestFlight → revisar**. Crea los tres identificadores y dice qué falta.
4. Abrí cada identificador, **App Groups → Configure**, y marcá el grupo. La API de Apple no permite hacerlo sola.
5. En [App Store Connect](https://appstoreconnect.apple.com/apps), creá la app con el identificador `io.github.niiihuel.dnw`. El nombre de la ficha tiene que ser único en la tienda; en el teléfono siempre dice "dnw".
6. En **Usuarios y acceso**, invitá a la otra persona con el rol Marketing y acceso solo a esta app. En **TestFlight**, creá un grupo interno con la distribución automática activada y agregá a los dos.
7. Seguí con el servidor: la app necesita su dirección antes de subir.

### 2. Servidor

1. En [Keys](https://developer.apple.com/account/resources/authkeys/list), creá una clave de Apple Push Notifications service para el entorno Production y descargá el `.p8`. Se descarga una sola vez.
2. Creá `.env` y levantá todo:

   ```sh
   bash setup.sh ~/Descargas/AuthKey_XXXXXXXXXX.p8 <Team ID>
   docker compose up --detach --build --wait
   ```

3. Dale una dirección pública. Con una cuenta gratis de [Tailscale](https://tailscale.com) no hace falta dominio ni abrir puertos en el router:

   ```sh
   docker compose --profile tunnel up --detach
   docker compose logs tunnel                                      # abrí el enlace y entrá a tu cuenta
   docker compose exec tunnel tailscale funnel --bg 3000           # muestra la dirección: https://dnw.….ts.net
   ```

   En [Machines](https://login.tailscale.com/admin/machines), abrí el menú de `dnw` y elegí **Disable key expiry**. Si no, [a los 180 días](https://tailscale.com/kb/1028/key-expiry) el servidor deja de verse.

4. Poné esa dirección, sin barra al final, en `PUBLIC_URL` dentro de `.env` y volvé a correr `docker compose --profile tunnel up --detach`.
5. Cargá la misma dirección en el secreto `DNW_SERVER` de GitHub y corré **Actions → TestFlight → subir**. La app queda apuntando a ese servidor.

### 3. Copias de seguridad

Cada día queda una copia en `copias/`, y se guardan las de los últimos 30. La base va cifrada con `BACKUP_KEY`, que está en `.env`; los dibujos ya salieron cifrados de los teléfonos. **Llevá `copias/` y `.env` a otro disco cada tanto**: si se rompe este, es lo único que queda.

Para volver desde una copia en una máquina nueva, poné ahí las dos cosas y restaurá antes de levantar el resto. Un teléfono que encuentra el servidor vacío cree que le cerraron la sesión.

```sh
docker compose run --rm --build backup bun src/backup.ts restore    # la última; para otra: restore 2026-01-31
```

Antes de prender el túnel, borrá el `dnw` viejo de [Machines](https://login.tailscale.com/admin/machines): así la dirección sigue siendo la misma.

### 4. Entrar

La primera persona toca **Crear nuestro espacio**; la segunda, **Tengo un código**. Después de eso el servidor no acepta a nadie más.
