# Anonimizador de Alumnos

[Read in English](README.md)

App para Mac que sustituye los nombres de tus alumnos por códigos (`ALU-001`, `ALU-002`…) antes de pasarle un archivo, una carpeta o un texto a una IA, y que vuelve a poner los nombres reales cuando la IA te lo devuelve.

**Nada sale de tu Mac.** La app no se conecta a internet. (Las copias de seguridad automáticas van a la carpeta que tú elijas; si está en iCloud Drive, iCloud las sube, siempre cifradas.)

## Cómo se usa

1. **Primera vez:** crea una contraseña. Con ella se cifra la *bóveda*, el archivo que guarda qué código corresponde a cada alumno.
2. **Anonimizar:** arrastra un archivo o una carpeta. Si hay nombres dudosos, la app te pregunta qué hacer con cada uno. Después te enseña **el original y la copia lado a lado** y, cuando das el visto bueno, guarda la copia. El original nunca se modifica.
3. Pásale la copia a la IA. El botón **Copiar instrucciones para la IA** te da un texto para que no cambie los códigos.
4. **Revelar:** arrastra lo que te devuelva la IA y guarda una copia con los nombres reales.

## Secciones

- **Anonimizar:** Excel, CSV, Word, PowerPoint, texto, PDF, imágenes o carpetas enteras.
- **Revelar:** Excel, CSV, Word, PowerPoint, texto, PDF, imágenes o carpetas. Reconoce los códigos aunque la IA cambie el guion (`ALU‑001`, `ALU 001`).
- **Texto:** pega un texto y copia el resultado.
- **Alumnos:** editar, añadir apodos, unir duplicados, clases y cursos, borrar alumnos o una clase entera a final de curso.
- **Palabras:** tus listas de lo que hay que tapar siempre y de lo que no hay que tapar nunca.
- **Historial:** qué has anonimizado y cuándo. Va cifrado dentro de la bóveda y solo guarda códigos.
- **Ajustes:** Touch ID, bloqueo automático, contraseña, copias de seguridad, datos tapados guardados, barra de menús y atajos.

### Perfiles

Si preparas a menudo el mismo tipo de archivo (por ejemplo, el que exporta la plataforma del centro), marca una vez qué hacer con cada columna y guárdalo con el menú **Perfil**. La próxima vez que abras uno con esas columnas, aunque estén en otro orden o en otra fila, aparecerán ya marcadas. También sirve para las listas que haya dentro de una carpeta.

### Antes de guardar

La copia se prepara aparte y no se guarda nada hasta que la aceptas. En la comparación puedes:

- ver las celdas, los párrafos o las páginas que cambian, resaltados;
- escribir una palabra que se haya quedado a la vista para taparla siempre y rehacer la copia;
- en un PDF o una imagen, **arrastrar un recuadro** sobre lo que la app no haya visto, como un nombre escrito a mano, y poner encima el código del alumno. El recuadro se puede repetir en todas las páginas o en los demás exámenes.

Si prefieres guardar directamente, desmarca *Ver original y copia antes de guardar*.

### Desde cualquier app

- **⌃⌥⌘A** anonimiza el portapapeles y **⌃⌥⌘R** lo revela.
- Icono de la barra de menús (birrete).
- Selecciona texto › clic derecho › **Servicios** › *Anonimizar texto* o *Revelar nombres*. Si no aparece, actívalo en Ajustes del Sistema › Teclado › Funciones rápidas de teclado › Servicios › Texto.

Si en el texto queda algún nombre dudoso, no se sustituye a ciegas: se abre la app para que lo revises.

## Qué se sustituye

- **Nombre completo, o nombre y un apellido, si solo puede ser un alumno:** automático, en cualquier orden y con cualquier separador (`LÓPEZ GARCÍA, MARÍA`, `Maria_Lopez_Garcia`, `MariaLopezGarcia`).
- **Nombres o apellidos sueltos («habla con María»):** la app pregunta. Puedes sustituir, tapar (con `[NOMBRE-1]`, que se puede revelar) o dejarlo.
- **DNI/NIE, teléfonos, correos e IBAN** en cualquier sitio, y **fechas de nacimiento** (que pasan a la edad). Cada dato lleva su número (`[TELÉFONO-1]`, `[DNI-2]`, `[16 años-1]`; lo dudoso que tapes, `[NOMBRE-3]`) y se guarda cifrado en la bóveda, como los códigos de los alumnos: **al revelar vuelve a ser lo que era**, en cualquier formato. El mismo dato lleva siempre el mismo número, aunque esté escrito de otra forma (`612 34 56 78` y `612345678`). En las carpetas viaja también en el respaldo cifrado, así que se recupera aunque se pierda la bóveda. Se puede desactivar en Ajustes, y allí se pueden borrar los que haya guardados.
- **Tus palabras:** lo que pongas en *Tapar siempre* (el nombre del centro, un mote, una dirección) se cambia por la etiqueta que elijas, como `[CENTRO]`, o por el código de un alumno. Al revelar vuelve a ser lo que era, si ninguna otra palabra usa la misma etiqueta. Lo que pongas en *No tapar nunca* (un autor, una calle) se deja y no se pregunta por ello; el nombre completo de un alumno se tapa siempre.
- **Personas que no están en la bóveda** (opcional): usa el reconocimiento de nombres de macOS. Puede equivocarse o no ver alguno.

En Excel, además de las celdas: nombres de hojas, fórmulas, comentarios, enlaces `mailto:`, listas desplegables, encabezados, gráficos, tablas, tablas dinámicas (se vacían y Excel las rehace), autores, propiedades y miniatura. En Word y PowerPoint: texto partido en fragmentos, control de cambios, comentarios y sus autores, encabezados, notas, cuadros de texto, gráficos incrustados y propiedades.

Al terminar, la app **vuelve a abrir cada archivo y comprueba** que no queda ningún nombre completo. En una carpeta, el archivo que no supera la comprobación no se copia.

### PDF e imágenes

- **PDF con nombres:** cada página se convierte en una imagen con cada nombre cubierto por su código, y por debajo lleva el texto, ya con los códigos, para que la IA pueda leerlo. Conserva los **enlaces, los formularios y los marcadores**, con los nombres cambiados (los enlaces a un correo o los que había sobre un nombre se quitan). Debajo del recuadro no queda nada a la vista de la IA: ni el nombre, ni propiedades, adjuntos, comentarios, partes recortadas o texto escondido bajo un rectángulo negro. La app vuelve a leer lo tapado para comprobar que ya no se ve.
- **Revelar un PDF o una imagen tapados:** lo que se tapa viaja **cifrado dentro del propio archivo**, como la columna de respaldo de Excel. Al revelarlo, cada nombre, teléfono o recuadro vuelve a verse tal cual estaba, y los campos y marcadores recuperan su texto. Se puede desactivar; entonces, al revelar, el nombre se escribe encima de cada código. En un PDF o una imagen que haya hecho la IA, también se pone el nombre encima de cada código.
- **PDF sin nombres:** si solo lleva texto, sigue siendo texto, pero se vuelve a escribir sin propiedades ni adjuntos (los enlaces, formularios y marcadores se conservan). Si lleva imágenes, partes recortadas o texto que no se ve, se convierte también en imágenes, para que no viaje nada escondido.
- **Escaneos y fotos:** se leen con el reconocimiento de texto de macOS, aunque estén torcidos o girados. Si una palabra se parece a un nombre pero no coincide del todo, te pregunta.
- **Fotos:** a la copia solo pasan los píxeles. Se quitan la ubicación, la fecha, el autor, el modelo de móvil, la miniatura y el vídeo de las fotos en movimiento. También en las imágenes de dentro de un Word, PowerPoint o Excel, en las que además se tapan los nombres.
- Si lo prefieres, puedes pedir que los PDF e imágenes con nombres no se copien o se copien tal cual.

## Límites que debes conocer

- **Letra manuscrita o borrosa:** puede escaparse. Mira siempre la comparación y tapa a mano lo que falte.
- **Caras:** la app no las tapa. Una foto en la que se reconoce a un alumno sigue siendo un dato personal.
- **Las páginas de un PDF con nombres son imágenes** (a 200 ppp) con su texto debajo. Los botones con acciones y las firmas digitales no se conservan: se ven como parte de la página.
- **Vídeos, sonidos, fotos RAW e imágenes EMF/WMF de Office:** no se pueden leer ni limpiar; la app avisa de que están ahí.
- Un PDF con más de 300 páginas escaneadas no se procesa: divídelo. Leer una página escaneada lleva unos segundos.
- **Nombres de una o dos letras** (Bo, Li) sueltos no se detectan, aunque sí dentro del nombre completo.
- **Otras pistas** («el hermano de la delegada», un mote que no esté en la bóveda, una foto) solo las puedes ver tú.
- **Nombres sueltos sustituidos:** al revelar vuelven como nombre completo («se sienta con Pedro» pasa a «se sienta con Pedro Ruiz Gil»). Una fórmula que busque por el nombre de pila (por ejemplo, `CONTAR.SI(B2:B4;"María")`) deja de coincidir.
- **Dos alumnos con exactamente el mismo nombre** comparten código: distínguelos en la lista (por ejemplo, «Ana Gil (A)»).
- No admite `.xls` antiguos ni archivos con contraseña.
- Un código sigue siendo un dato personal según el RGPD, porque tú puedes revertirlo. Reduce muchísimo el riesgo, pero no es anonimato completo.

## Respaldo cifrado

La copia puede llevar una columna (o, en las carpetas, un archivo oculto `.respaldo_cifrado.json`) con cada nombre cifrado con tu contraseña. Los PDF y las imágenes tapados llevan dentro, también cifrado, lo que se tapó. Si pierdes la bóveda, crea otra **con la misma contraseña** y revela la copia: se recuperan los alumnos y lo tapado.

Si un archivo viene de **otra bóveda**, la app no usa los códigos de la tuya (serían de otras personas): usa el respaldo del propio archivo y, si hace falta, te pide la contraseña de entonces.

## Seguridad

- Bóveda: AES-256-GCM, con la clave derivada de tu contraseña mediante PBKDF2-SHA256 (600 000 iteraciones). Está en `~/Library/Application Support/AnonimizadorAlumnos/`.
- Touch ID: la contraseña se guarda cifrada con una clave del Secure Enclave que solo funciona con tu huella.
- Se bloquea sola por inactividad, al bloquear la pantalla y al dormir el Mac.
- Si olvidas la contraseña, **no hay forma de recuperar los nombres**.
- Si cambias la contraseña, los archivos y copias anteriores siguen protegidos con la antigua.
- Al borrar alumnos, sus nombres siguen (cifrados) en las copias de seguridad y respaldos que ya existan. La app te ofrece borrar las copias automáticas.
- La bóveda guarda también, cifrados, los teléfonos, DNI, correos y demás datos que tapes, para poder revelarlos. Se borran desde Ajustes (los números no se vuelven a usar).

Para avisar de un fallo de seguridad, mira [SECURITY.md](SECURITY.md).

## Instalar

1. Descarga el `.zip` de la última versión en [Releases](https://github.com/jorgegonzalez02-9/student-anonymizer/releases), descomprímelo y arrastra la app a *Aplicaciones*.
2. La app todavía no está notarizada por Apple (hace falta una cuenta de desarrollador de pago), así que la primera vez macOS la bloqueará: ve a **Ajustes del Sistema › Privacidad y seguridad** y pulsa **Abrir igualmente**. También puedes compilarla tú (abajo).

Necesita macOS 13 Ventura o posterior. Es universal: chip Apple e Intel.

## Compilar

Requiere Xcode.

```bash
./scripts/build_app.sh
```

Crea `Anonimizador de Alumnos.app` (universal: Intel y chip Apple) y `dist/Anonimizador-de-Alumnos.zip`. Con `--native` compila solo para este Mac, más rápido.

Sin un certificado «Developer ID» (cuenta de desarrollador de pago), en otros Macs macOS mostrará un aviso al abrirla por primera vez. Con él, el propio guion firma y notariza: las instrucciones están al principio de `scripts/build_app.sh`.

### Pruebas

```bash
swift test
```

### Estructura

- `Sources/AnonCore`: bóveda, detección de nombres y datos, Excel/CSV/Word/PowerPoint, PDF e imágenes, carpetas.
- `Sources/Anonimizador`: la interfaz (SwiftUI).
- `Sources/anon-cli`: herramienta de línea de comandos para pruebas.
- `Tests`: pruebas automáticas. Además, los resultados de Excel y Word se han abierto y comparado en Microsoft Office 16.78.
- `Resources/Localization`: textos en español, catalán e inglés. `scripts/localize.py` comprueba que no falte ninguno.

## Cómo se ha hecho

La ha diseñado, dirigido y probado un docente para usar la IA con sus clases sin exponer a sus alumnos. El código se ha escrito con [Claude Code](https://claude.com/claude-code).

## Licencia

Copyright © 2026 jorgegonzalez02-9 y colaboradores.
Con licencia EUPL ([Licencia Pública de la Unión Europea v1.2](LICENSE)), una licencia de software libre pensada para el sector público y disponible en todas las lenguas oficiales de la UE.
