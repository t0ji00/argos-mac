<p align="center"><img src="docs/logo.png" width="128" alt="Logo: un escudo con un ojo"></p>

# Argos

Versión 2.4 · Proyecto personal, sin garantía · Código disponible para uso no comercial

App nativa para macOS, escrita solo en Swift, que enseña qué pasa en tu Mac: conexiones, puertos, procesos, programas que arrancan solos, cookies, extensiones, agentes de IA, consumo y temperatura. Avisa de lo que conviene revisar y te deja actuar, siempre con confirmación.

![Inicio en tema claro](docs/inicio-claro.png)

> [!WARNING]
> Esta app puede cerrar y pausar procesos, mover archivos a cuarentena, desactivar inicios automáticos, cambiar reglas del cortafuegos y volver a firmar tus programas. Nada de eso ocurre solo: cada acción explica lo que va a hacer y espera tu confirmación. Aun así, cerrar o bloquear lo que no debes puede hacerte perder trabajo o dejarte sin red. Úsala bajo tu responsabilidad: es un proyecto personal, no lo ha revisado nadie externo y no tiene garantía ni soporte.

## Qué hace

- **Inicio:** resumen, recomendaciones y estado de FileVault, cortafuegos, Gatekeeper y SIP.
- **Conexiones y puertos:** entrantes, salientes y locales, con el programa que hay detrás. Incluye las del sistema y las de otros usuarios.
- **Consumo de internet:** cuánto baja y sube cada programa o proyecto, por día.
- **Rendimiento:** procesador, gráfica, temperatura, memoria, disco, red y energía, con gráficas de hasta 24 horas y los programas que más consumen.
- **Barra de menús:** un solo botón con el escudo y las cifras que elijas, y un panel rápido al pulsarlo.
- **Segundo plano:** al cerrar la ventana, Argos sale del Dock y sigue vigilando desde el escudo.
- **Procesos:** memoria, CPU, firma y un color para cada uno.
- **Inicio automático, cookies y extensiones:** qué arranca solo, también los ayudantes que llevan dentro las apps y las extensiones del sistema, y qué guarda el navegador. Nunca lee el valor de las cookies.
- **Agentes:** agentes de IA y servidores MCP en marcha, lo que han lanzado y a qué servicios parecen conectarse.
- **Protección:** compara archivos y conexiones con reglas y listas públicas, relaciona comportamientos sospechosos y puede vigilar archivos señuelo contra ransomware.
- **Cortafuegos y antivirus de macOS:** ver y agregar reglas, y consultar el estado de XProtect.
- **Firmar:** firma tus propios programas con un certificado local y sella tus scripts para saber si cambian.
- **Notificaciones:** agrupadas, por gravedad y con horas de silencio. También avisan si el Mac está muy caliente un buen rato, falta espacio o un programa consume mucho.
- **Avisos en el iPhone:** con Recordatorios de Apple, sin instalar nada en el teléfono. Vienen apagados.
- **Permisos de Argos:** una pantalla en Ajustes con cada permiso, para qué sirve y si está concedido. Mirarla no pide nada.
- **Resumen semanal:** lo más importante de los últimos 7 días, con un PDF que puede ocultar tu usuario, las rutas y las direcciones.
- **Historial:** lo que cambió y lo que hiciste. La cuarentena y otros cambios se pueden deshacer.

### Los colores

| Color | Significado |
| --- | --- |
| Azul | Legítimo: firma verificada y sin señales de alerta |
| Amarillo | Conocido: se sabe qué es, pero conviene tenerlo presente |
| Rojo | Sospechoso: tiene una señal de alerta |
| Gris | Sin clasificar: falta información |

Puedes cambiar los tonos y el color de cada elemento. Marcar algo no lo bloquea.

## Capturas

Todo lo que aparece en ellas es inventado. La barra lateral está recortada.

Las cifras de la barra de menús, sin minigráficas y con ellas:

![Cifras de la barra de menús](docs/barra.png)

| Panel de la barra de menús | Temperatura |
| --- | --- |
| ![Panel rápido con el consumo y los botones](docs/barra-panel.png) | ![Temperatura del procesador, la gráfica y la batería](docs/temperatura.png) |

| Rendimiento | Resumen semanal |
| --- | --- |
| ![Rendimiento](docs/rendimiento.png) | ![Resumen semanal](docs/resumen.png) |

| Consumo de internet | Notificaciones |
| --- | --- |
| ![Consumo de internet por programa](docs/internet.png) | ![Ajustes de notificaciones](docs/avisos.png) |

| Avisos en el iPhone | Permisos de Argos |
| --- | --- |
| ![Ajustes de los avisos en el iPhone](docs/iphone.png) | ![Pantalla Permisos de Argos](docs/permisos.png) |

| Lo que arranca solo | Conexiones |
| --- | --- |
| ![Inicio automático](docs/inicio-automatico.png) | ![Conexiones](docs/conexiones.png) |

| Inicio, tema oscuro | Procesos |
| --- | --- |
| ![Inicio en tema oscuro](docs/inicio-oscuro.png) | ![Procesos con colores](docs/procesos.png) |

| Protección | Cortafuegos |
| --- | --- |
| ![Protección](docs/proteccion.png) | ![Cortafuegos](docs/cortafuegos.png) |

| Agentes | Firmar |
| --- | --- |
| ![Agentes](docs/agentes.png) | ![Firmar](docs/firmar.png) |

## Requisitos

- macOS 13 o posterior.
- Las herramientas de línea de comandos de Apple (`xcode-select --install`). No hace falta Xcode.

Solo se ha probado en un Mac con Apple silicon y macOS 27. En Intel y en versiones anteriores debería compilar, pero no está comprobado.

## Compilar

Para compilar y pasar las pruebas sin instalar nada:

```bash
swift construir.swift --sin-instalar
```

La app queda en `salida.noindex/Argos.app`.

Para instalarla en `~/Applications` hay dos opciones:

**Con tu propio certificado (recomendado).** macOS debería conservar los permisos de la app cuando la vuelvas a compilar.

```bash
swift crear-firma.swift
```

```bash
swift construir.swift
```

El primero crea una sola vez un certificado en tu llavero de inicio de sesión y guarda su huella en `firma-local.txt`, que Git ignora. No cambia en qué confía tu Mac. El segundo compila, prueba, firma e instala. macOS te preguntará si `codesign` puede usar la clave: pulsa «Permitir», no «Permitir siempre».

**Sin certificado.** Usa una firma sin identidad (ad hoc). Funciona, pero macOS olvida los permisos cada vez que recompilas.

```bash
swift construir.swift --adhoc
```

Cierra Argos antes de reinstalarlo, con «Salir y dejar de vigilar»: cerrar la ventana no basta. Para guardar antes en un zip la versión instalada, con sus datos y ajustes:

```bash
swift construir.swift --guardar
```

No se ofrece una app ya compilada: no está firmada por un desarrollador de Apple ni notarizada, así que está pensada para que la compiles en tu propio Mac. Por dentro, algunas carpetas y el identificador conservan un nombre anterior, `MonitorSeguridad`.

## Avisos en el iPhone

macOS no pasa al iPhone las notificaciones de una app que solo está en el Mac. Argos lo resuelve con Recordatorios: crea uno con alarma en su propia lista, «Argos», e iCloud lo lleva al teléfono.

1. En Ajustes > Avisos, enciende «Avisar también en el iPhone».
2. Acepta el permiso de Recordatorios que pide macOS. Argos no lo pide hasta que enciendes la opción.
3. Pulsa «Enviar prueba al iPhone» y mira cuándo suena.

Hace falta que el Mac y el iPhone usen la misma cuenta de iCloud, con Recordatorios activado.

- **Texto general.** Llega algo como «Argos: 1 aviso grave. Míralo en tu Mac». Puedes incluir el detalle, pero entonces los nombres de programas, rutas y direcciones pasan por iCloud y pueden verse con el iPhone bloqueado.
- **No es inmediato.** La alarma se pone unos minutos después, porque una ya vencida al sincronizarse podría no sonar. De fábrica suena entre 2 y 3 minutos después, y puedes elegir 1, 2, 5 o 10. Si el iPhone no tiene conexión, puede llegar más tarde. Se ha probado una vez en un iPhone real, con el margen de 1 minuto, y sonó en torno a un minuto después. No es un tiempo garantizado.
- **Sin repetir.** Usa los mismos filtros que las notificaciones y envía como mucho 12 al día. Cuando sale un recordatorio, la notificación del Mac no hace ruido: el sonido lo pone Recordatorios. Si abres Argos antes, los recordatorios pendientes se quitan.

## Permisos que puede pedir

Funciona sin conceder ninguno, con menos información.

| Permiso | Para qué |
| --- | --- |
| Notificaciones | Avisarte de novedades |
| Recordatorios | Avisarte también en el iPhone, solo si lo enciendes. macOS da acceso a todos; Argos toca únicamente los que crea |
| Acceso total al disco | Ver las cookies de Safari y las de otros navegadores si macOS no deja leerlas |
| Documentos, Escritorio, Descargas | Solo si activas los señuelos o la vigilancia de Descargas, o si eliges o importas algo que esté ahí |
| Contraseña de administrador | Cambiar el cortafuegos, leer sus reglas activas, firmar, sellar y deshacer una firma. Solo cuando pulsas; la pide macOS y la app no la ve |
| Abrir al iniciar sesión | Está apagado hasta que lo actives |

## Seguridad de la propia app

Lo que la protege:

- **Rechaza código ajeno.** Desde la 2.4 usa Hardened Runtime, sin excepciones. Las versiones hasta la 2.3.1 no rechazaban el código que otro programa de tu usuario inyectara al abrirlas; se corrigió en la 2.4, la primera publicada aquí.
- **Un solo derecho especial declarado,** el que macOS exige para llegar a Recordatorios.
- **Datos solo para tu usuario:** carpetas con permisos 700 y archivos con 600.
- **Descargas solo por HTTPS,** sin seguir desvíos a otros servidores.
- **Herramientas de macOS por su ruta completa** y sin heredar tus variables de entorno. Los nombres y rutas de otros programas no se interpretan como órdenes ni como formato.
- **Solo sus recordatorios.** Los busca por el identificador que guardó al crearlos, y una prueba automática falla si el código intenta recorrer los demás.

Lo que no puede evitar:

- **No está aislada (sandbox):** no podría ver el resto del Mac.
- **Otro programa con tu mismo usuario** podría leer o borrar sus datos, o sustituir la app en `~/Applications`.
- **El acceso total al disco es muy amplio.** Si no te interesan las cookies de Safari, no lo des.
- **No la ha revisado nadie externo,** ni Apple ni una auditoría independiente.

## Límites

- **No sustituye a un antivirus.** Lo complementa.
- **No bloquea antes de abrir.** Analiza lo que ya está en el Mac, así que no puede impedir que un programa se ejecute.
- **No lo ve todo.** Las conexiones del sistema y de otros usuarios se leen cada cierto tiempo, y las que duran menos de un minuto pueden no salir. macOS tampoco deja ver sin contraseña las apps que se abren al iniciar sesión.
- **Puede perderse cosas breves.** Revisa cada pocos segundos: una conexión o un programa muy corto puede escaparse.
- **La temperatura no es un dato oficial.** Sale de sensores internos que Apple no documenta y solo se ha comprobado en un Mac con Apple silicon. Si faltan, sale «–» y queda el estado térmico de macOS, que sí es oficial. El aviso de calor se ha probado con datos simulados.
- **El consumo de internet es un mínimo.** No cuenta lo que pasa con Argos cerrado, y las conexiones muy breves pueden escaparse.
- **En la barra de menús puede no caber todo.** Junto a la muesca, Argos quita cifras empezando por la última.
- **Solo vigila mientras está abierto**, con ventana o en segundo plano.
- **El servicio de una conexión es una deducción.** Varios servicios comparten direcciones, por eso pone «Probable». El contenido va cifrado y no se ve.
- **Puede haber falsas alarmas**, y que no salga nada no demuestra que el Mac esté limpio.
- **Los señuelos avisan tarde.** Lo que protege del ransomware es una copia de seguridad.
- **Una firma local vale en tu Mac.** No es de Apple y no dice que un programa sea seguro, solo que es tuyo y no ha cambiado.
- **La sección Firmar es nueva.** Se ha probado con un administrador simulado. Pruébala primero con la app de ejemplo.

## Privacidad

No hay cuentas propias, telemetría ni servidor propio. La temperatura y el consumo se leen y se quedan en tu Mac. Del uso de internet se guardan cantidades por programa durante 35 días, no direcciones ni contenido. Los datos se guardan en `~/Library/Application Support/MonitorSeguridad`; la parte de Firmar, en `/Library/Application Support/MonitorSeguridad-Firma`; y la clave opcional de abuse.ch, en el Llavero.

La app se conecta a internet para esto:

- **Descargar listas**, como mucho una vez al día. Se descargan enteras y se comparan en tu Mac: no se envían tus archivos, sus huellas ni tus conexiones a esos servicios. Se pueden desactivar en Protección.
- **Preguntar al DNS que usa tu Mac.** Consulta el nombre de las direcciones a las que te conectas y, si usas agentes, las direcciones de servicios conocidos, como Anthropic o GitHub. Tu proveedor de DNS puede ver esas consultas.

Si enciendes los avisos en el iPhone, el texto de cada recordatorio pasa por tu cuenta de iCloud. Lo envía macOS, no Argos.

Si importas un inventario, la app también consulta el estado de ese proyecto, pero solo en direcciones de tu propio Mac.

## Inventarios de agentes

Un inventario es un archivo JSON opcional que describe los agentes, procesos, puertos y servicios que esperas de un proyecto. La app lo compara con lo que ve y avisa de las diferencias. Es solo información: nunca se ejecuta nada de lo que contiene. Si tu proyecto tiene un servidor en tu propio Mac, el inventario puede indicar dónde consultar su estado. Hay uno en [`ejemplo/inventario-ejemplo.json`](ejemplo/inventario-ejemplo.json) y se importa desde Agentes.

## Probar «Firmar» sin riesgo

Esto crea una app que no hace nada en `salida.noindex/Prueba de firma.app`:

```bash
swift ejemplo/crear-ejemplo.swift
```

Elígela en Firmar, fírmala y luego deshaz la firma.

## Listas y reglas de terceros

No se incluyen en este repositorio. La app las descarga de su origen, y cada una tiene sus propias condiciones:

| Fuente | Para qué | Condiciones |
| --- | --- | --- |
| [Elastic protections-artifacts](https://github.com/elastic/protections-artifacts) | Reglas de malware para macOS | Elastic License 2.0 |
| [Spamhaus DROP](https://www.spamhaus.org/blocklists/do-not-route-or-peer/) | Redes controladas por delincuentes | © The Spamhaus Project SLU; consulta sus condiciones |
| [MalwareBazaar](https://bazaar.abuse.ch) y [ThreatFox](https://threatfox.abuse.ch), de abuse.ch | Huellas y direcciones de malware | Necesitan una clave gratuita; gratis para uso no comercial |

También lee las reglas de XProtect que ya trae macOS, sin copiarlas aquí. Los nombres y marcas de otras empresas pertenecen a sus dueños, y este proyecto no está afiliado a ninguna.

## Contribuir

Puedes hacer una copia (fork) y cambiarla a tu gusto, dentro de lo que permite la licencia. Los cambios a este repositorio llegan como propuestas (pull requests) y solo entran si t0ji00 los aprueba. Al proponer un cambio aceptas que se publique con esta misma licencia.

Antes de proponer algo, pasa las pruebas con `swift construir.swift --adhoc --sin-instalar`. No incluyas datos de tu Mac en capturas, pruebas ni inventarios.

## Licencia

[PolyForm Noncommercial 1.0.0](LICENSE.md). Puedes usar, modificar y compartir Argos solo con fines no comerciales. Para cualquier uso comercial, incluido un producto de pago, pide antes permiso a t0ji00.

Si compartes Argos o una copia modificada, incluye la licencia y el aviso de [`NOTICE`](NOTICE):

> Required Notice: Copyright 2026 t0ji00
