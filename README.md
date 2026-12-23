# dnw

App de iPhone para dos personas, con servidor propio. Está en desarrollo.

| Carpeta | Qué hay |
|---|---|
| `ios/App` | La app |
| `ios/Widgets` | Los widgets |
| `ios/NotificationService` | Procesa cada aviso antes de que se muestre |
| `ios/Packages/CoreKit` | Lo que comparten las tres |
| `server` | Bun, Elysia, PostgreSQL y Garage (archivos) |
| `scripts` | Proyecto de Xcode, firma y capturas |

Necesita iOS 26. No hace falta una Mac: compila, firma y sube a TestFlight desde GitHub Actions.

## Probar el código

```sh
cd server && bun install && bun run check && bun run test    # servidor (necesita Docker)
python3 -m unittest discover -s scripts                      # firma

# CoreKit, en Linux
docker run --rm -v "$PWD/ios/Packages/CoreKit:/src:ro" -w /src swift:6.4 swift test --scratch-path /tmp/build
```

La app se compila en cada push mientras el repo es público. Con el repo privado, los minutos de Mac descuentan del plan de GitHub y se compila a mano, en **Actions → CI → Run workflow**. Las capturas del simulador quedan en la corrida.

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

3. Corré **Actions → TestFlight → revisar**. Crea los tres identificadores y dice qué falta.
4. Abrí cada identificador, **App Groups → Configure**, y marcá el grupo. La API de Apple no permite hacerlo sola.
5. En [App Store Connect](https://appstoreconnect.apple.com/apps), creá la app con el identificador `io.github.niiihuel.dnw`. El nombre de la ficha tiene que ser único en la tienda; en el teléfono siempre dice "dnw".
6. En **Usuarios y acceso**, invitá a la otra persona con el rol Marketing y acceso solo a esta app. En **TestFlight**, creá un grupo interno con la distribución automática activada y agregá a los dos.
7. Corré **Actions → TestFlight → subir**.

### 2. Servidor

1. En [Keys](https://developer.apple.com/account/resources/authkeys/list), creá una clave de Apple Push Notifications service para el entorno Production y descargá el `.p8`. Se descarga una sola vez.
2. Creá `.env` y levantá todo:

   ```sh
   bash setup.sh ~/Descargas/AuthKey_XXXXXXXXXX.p8 <Team ID>
   docker compose up --detach --build --wait
   ```

### 3. Aviso de prueba

1. En cada teléfono, abrí la app, permití los avisos y poné el widget "Último aviso" en la pantalla de inicio.
2. Volvé a la app y tocá **Compartir el código de este teléfono**.
3. Mandá el aviso con los dos códigos:

   ```sh
   docker compose exec server bun src/test-push.ts <código> <código>
   ```

Está bien si en los dos dice "Llegó en … segundos" y el widget muestra la hora del aviso. Si dice que la extensión no corrió, falló la firma de `NotificationService`.

Para medir los widgets durante dos días, un aviso en silencio por hora (más seguido se acaba el cupo diario de iOS):

```sh
docker compose run --detach --name medicion server bun src/test-push.ts --every 60 --times 48 <código> <código>
docker logs medicion    # lo que contestó Apple
```

La app cuenta cuántos llegaron y cuántos tomó el widget en menos de 5 minutos. La meta es 9 de cada 10.
