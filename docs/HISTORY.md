# Historia de Chroma Orchestra

Detalle de diseño de los slices ya hechos, del 11 al 21, tal como estaba en el roadmap. Los slices 1 a 10 no llegaron a tenerlo aquí. Lo que hay que saber para trabajar está resumido en [`CLAUDE.md`](../CLAUDE.md), y lo que sigue pendiente, en [`ROADMAP.md`](ROADMAP.md): este archivo solo se consulta cuando hace falta el porqué de una decisión antigua.

### Slice 11 — Herramientas de paisaje y paleta cromática armónica

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

`dsp_core` y Godot. Separar el color del instrumento, para dibujar paisajes con libertad.

- **La herramienta decide el papel musical:**
  - Carboncillo o tiza: bajo y sostén grave (cello, nota pedal).
  - Acuarela o spray: acorde o colchón (viola).
  - Plumilla o lápiz: línea melódica (clarinete).
  - Gotas o puntos: arpegios y chispas (arpa, celesta).
- **El color decide la armonía, siempre dentro del acorde activo:** de 12 a 16 colores por bioma, según su zona cromática y su luminosidad.
  - Oscuros: fundamental y quinta.
  - Medios: cuerpo del acorde.
  - Claros y vivos: tensiones (séptima y novena) y octava alta.
- **Límite:** el techo sigue en 24 voces. El colchón gasta varias por capa, así que el reparto se decide y se prueba en `dsp_core` antes de pasar a Godot.
- **Capas (`layer_pool.gd`):** los trazos comparten capa por herramienta y cercanía, ya no por color. El trazo ancla sigue mandando.
- **Estética:** el papel se nota en la forma y el gesto, no en menús ni nombres técnicos.

**La longitud del trazo es el ciclo de su motivo.**
- El reloj de acordes es siempre global: todas las capas cambian de acorde a la vez y no hay choques armónicos.
- La longitud del trazo fija cuánto dura el bucle de su capa. Corto: ostinato de 1 o 2 tiempos, adaptado al acorde activo. Medio: frase de 1 o 2 compases. Largo: la frase completa.
- **Decidido:** el ciclo sustituye a la velocidad del Slice 7 (2x, 1x o 0,5x), para que un mismo gesto no mande dos cosas que compitan.
- **Decidido:** la nota pedal del Slice 10 no cambia. Un trazo largo, liso y en el tercio inferior sigue siendo una sola nota.

**El eje Y es la densidad vertical del acorde (herramientas polifónicas y spray).**
- Arriba del todo, solo la nota más aguda y aérea; abajo del todo, solo la fundamental; en la franja central, el acorde completo.
- Ahorra voces y evita el barro en graves y medios.
- **Decidido:** la acuarela y el spray usan esta regla: 1 voz arriba, de 3 a 4 en el centro y 1 abajo. El lápiz y la plumilla conservan el registro del Slice 7 (`register_shift`, ±7).

**Borrado parcial con máscara de fase.**
- La goma ya borra por trozos (Slice 10), pero solo en el dibujo: la capa se aligera entera. Falta que calle justo el tramo borrado.
- Cada capa lleva un `uint32_t phase_mask`: 32 tramos de su ciclo. La máscara es relativa a cada trazo (de 0 a 1 de su arco original), nunca al eje X global.
- Borrar un tramo apaga sus bits sin reiniciar la fase: no hay disparos nuevos en ese tramo, las notas sostenidas se sueltan con un *release* suave y las pulsadas decaen solas.
- La máscara es un evento discreto y va por la cola SPSC. Deshacer la restaura.
- **Decidido:** si varios trazos comparten capa, su máscara es la unión (OR) de las de sus trazos vivos: un tramo suena mientras lo conserve alguno. Si queda en 0, la capa se libera.

**Modo espejo (hecho en el Slice 12b).** El Slice 11 solo dejó la capa lógica separada de las copias visuales. Simetría por niveles: `2x` vertical, `4x` por cuadrantes, `6x` y `8x` radial o mandala.
- **Regla estricta del motor:** un trazo simétrico es una única capa lógica. Nunca N capas duplicadas que agoten las 24 voces.
- El nivel modula el espacio y la armonía:
  - `2x`: apertura estéreo o antifonía izquierda-derecha.
  - `4x`: la apertura más una voz espejo dentro del acorde. Esa voz cuenta en el límite de 24.
  - `6x` y `8x`: sensación ligera de canon o eco espacial, con el Delay global (Slice 12b).
- En la tinta muda solo actúa en el dibujo.
- La goma parcial refleja el borrado en todas las copias y actualiza la única `phase_mask`.

### Slice 12 — Matices: efectos reales, en lugar de los remolinos

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** solo pinceles que se pintan sobre el trazo (Agua, Eco y Brisa). Los nodos de envío con hilos a lápiz se descartan.
- **Decidido:** tres buses globales; el Agua entra por la única Reverb.
- **Decidido:** con Matices en la mano, la goma quita solo el matiz elegido.

### Slice 12b — Modo espejo

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** `6x` y `8x` son mandalas con reflejo, no solo giros.
- **Decidido:** la simetría se fija al empezar cada trazo; cambiarla no toca lo ya pintado.
- **Decidido:** empujar, borrar o pintar un matiz en una copia lo hace en todas.
- **A revisar en el hito móvil:** empujar 32 trazos largos a `8x` cuesta hasta 3,6 ms de CPU por fotograma en el PC.

### Slice 13 — Piezas A A B B

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Por qué:** superar el techo de los bucles cortos de 4 compases, sin fatiga auditiva.
- **Decidido:** el orden por defecto es `A A B B`, no `A A B A` como se planteó. El motor admite cualquier orden de hasta 8 secciones.
- **Decidido:** las piezas duran 16 compases: `A A B B` si la progresión tiene 4 y `A B` si tiene 8.
- **Decidido:** la goma, los motivos y la nota pedal cuentan por sección, no por la pieza entera. En la B, la nota pedal es otra.
- **Decidido:** la sección se nota en la luz del fondo y en un saltito de la criatura, sin letras ni barra de progreso. El recorrido de la pieza queda para la línea de tiempo del Slice 14b.

### Slice 13b — Sala y presencia

**Completado y aprobado de oído.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** la anchura se añade solo en Side, para que en mono no se pierda nada. La orquesta pasa de -11 a -8 dB entre lado y centro; no se busca el -1 a -4 dB de los bucles de pop.
- **Decidido:** sin textura continua de ruido de fondo por bioma; solo el roce de cada ataque.
- **Decidido:** el arco crece desde abajo, porque la mezcla ya roza el limitador.
- **A revisar en el hito móvil:** 12 capas gastan un 7,8 % de un núcleo del PC sin matices. Falta medirlo en una tablet real.

**Para más adelante:**
- Aprovechar el margen de salida en tablet: hoy quedan unos 6 dB por debajo del limitador. Sin duplicar modos en la interfaz.
- Coro y percusión suave, sintetizados.

**Descartado:** usar audio de la carpeta Beatmaking. La referencia de timbres sigue siendo VSCO 2 CE (CC0).

### Slice 14a — Niveles por instrumento y exportar a `.wav`

`dsp_core`, puente y Godot. Que lo pintado se pueda equilibrar y sacar de la app.

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Niveles por instrumento:** sin faders, números ni decibelios a la vista. Un desplegable ligero desde la barra, como Fondos o la caja de acuarelas: cada instrumento es una mancha que se gradúa con un gesto directo, y un toque rápido devuelve el equilibrio inicial.
  - **Decidido:** el nivel es un parámetro continuo más (`std::atomic`, suavizado por muestra), nunca un evento de la cola. El neutro es 1, el tope 1,35 (+2,6 dB) y, con todos ahí, el sonido es idéntico bit a bit al Slice 13b.
  - **Decidido:** se aplica antes de los envíos. Callar un instrumento calla también lo que manda a la sala, al Agua, al Eco y a la Brisa.
- **Exportar la mezcla:** `.wav` con el mismo `process()`, más deprisa que en tiempo real y con otro `Engine`, sin tocar el que suena.
  - **Decidido:** parte de una foto del lienzo (escena, capas, gestos, máscaras, envíos, espejo y niveles) y toca una vuelta completa de la pieza, con entrada sin *click* y una cola natural de 3 a 4 s hasta el silencio.
  - **Decidido:** una sola duración, sin opción corta. El altavoz en silencio no afecta al archivo.
  - **Decidido:** WAV estéreo PCM de 24 bits, diálogo nativo para elegir dónde y nombre sugerido `chroma_<bioma>_<fecha>.wav`. Mientras se genera, solo un indicador suave.
  - **Decidido:** el renderizador debe admitir también una secuencia de eventos en el tiempo; la foto fija es su caso más simple. Es lo que usará el Slice 14b.
- **Para más adelante:** un nivel por capa sobre el propio trazo, con el mismo gesto, y exportar un archivo por instrumento.
- **A revisar:** la licencia del pack de acordes antes de compartir piezas hechas con sus progresiones.

### Slice 14b — Línea de tiempo y exportar a vídeo

`dsp_core` y Godot. Que una pieza se pueda volver a ver. Cuánto dura lo decide el Slice 13.

- **Grabar la pieza:** guardar los gestos con su beat (trazos, goma, matices, espejo, paisaje, escenas y niveles), no el audio. Con la semilla de la respiración, la misma grabación da siempre la misma música y el mismo dibujo.
  - **Decidido:** respeta Deshacer, y los ratos en los que se piensa entre dos trazos no se quedan como pausas largas.
- **Línea de tiempo animada:** la pieza vuelve a dibujarse sola mientras suena, desde el lienzo en blanco, sobre una tira de papel que se puede recorrer con el lápiz. Nada de pistas, rejillas ni letras.
  - **Decidido:** la tira refleja el recorrido `A A B B`. Al salir, el lienzo está como se dejó y se puede seguir pintando.
- **Exportar el vídeo:** la línea de tiempo fotograma a fotograma, sin barra ni cursor, con el audio del renderizador del Slice 14a, que recibe la grabación en lugar de una foto fija. Respeta los niveles, ignora el altavoz en silencio y conserva la cola final.
  - **Decidido:** `.mp4` con vídeo H.264 y audio AAC, diálogo nativo y nombre sugerido `chroma_<bioma>_<fecha>.mp4`.
  - **Decidido:** codifica el sistema operativo, sin `ffmpeg` ni ninguna otra dependencia externa: ni binarios que empaquetar ni licencias GPL en las tiendas, y codificación por hardware en las tablets.
  - **Decidido:** una interfaz común `VideoWriter` en C++, fuera de `dsp_core`, con una implementación por plataforma. En este slice, Windows con Media Foundation (`IMFSinkWriter`).
  - **Decidido:** en el móvil también se exporta dentro de la propia app: `AVAssetWriter` en iOS, y `AMediaCodec` con `AMediaMuxer` (NDK) en Android. Se implementan en el hito móvil.
  - **Decidido:** los tests validan el `.mp4` con `IMFSourceReader`.

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** el sonido de la repetición se toca entero en memoria y lleva el reloj del dibujo; el motor en vivo espera parado y sigue después en la misma muestra.
- **Decidido:** arrastrar hacia atrás deshace con el historial de la obra, sin guardar estados.
- **Decidido:** sin tope de duración. Acaba al final de una vuelta, con al menos 4 compases de obra terminada, más la cola de 4 s.
- **A revisar en el hito móvil:** mientras guarda el vídeo hay tres obras vivas a la vez, la del lienzo, la de la tira y la del vídeo. En una tablet puede convenir parar la de la tira.

### Slice 15 — Guardar y abrir obras

Que lo pintado siga ahí mañana, sin que nadie tenga que guardarlo.

- **Decidido:** se guarda solo, en segundo plano, y también al pasar a pausa. Sin botón de guardar, nombres ni diálogos.
- **Decidido:** la obra se abre por su estado final. Repetir la cinta en una tablet, de 6 a 8 veces más lenta que el PC, llevaría minutos en una obra larga.
- **Decidido:** las escenas viajan dentro con sus acordes, sin nada que las ate al pack.
- **Decidido:** la portada sigue siendo elegir bioma y pintar; el cuaderno es secundario.
- **Decidido:** el cuaderno es un botón en la esquina de la portada, no un objeto del paisaje.
- **Decidido:** quitar una obra es arrancar su hoja, sin preguntas. Donde no hay papelera del sistema se borra, y volver a pegarla antes de cerrar el cuaderno es la única red.

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.
- **A revisar en el hito móvil:** en una tablet, los trazos de una obra larga tardarían de 4 a 6 s en aparecer del todo (estimado, sin medir en ninguna). Lo más caro son los matices, que siguen en GDScript.

### Slice 15b — Lienzo nuevo desde la portada

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** tocar una criatura en la portada abre siempre un lienzo nuevo en blanco, sin pisar la obra anterior, que se queda guardada en el cuaderno.
- **Decidido:** las etiquetas van todas debajo de su criatura, a la misma distancia.

### Slice 16 — Dibujo

Que dibujar sea más cómodo, sin cambiar cómo suena lo que ya hay. Diseño cerrado; solo Godot: ni `dsp_core` ni el puente cambian. Va en dos tandas.

#### Slice 16a — Rehacer

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

- **Decidido:** simétrico a Deshacer, para trazos, goma, matices, paisaje y papelera. Botón junto a Deshacer, Ctrl+Y y Ctrl+Mayús+Z.
- **Decidido:** la pila se vacía cuando algo nuevo entra en el historial o al cambiar de obra; no con un roce descartado, una goma que no encuentra nada, empujar, los niveles, el fondo o el bioma.
- **Decidido:** lo deshecho no suena ni ocupa capa mientras espera, y al vaciarse la pila se liberan sus nodos.

#### Slice 16b — Grosor base y «Grafito»

**Completado y probado con la Wacom.** Cómo ha quedado, en `CLAUDE.md`.

**Grosor base: tres puntas (fina, normal y gruesa).** La punta fija entre qué anchos se mueve la presión, y cada herramienta recuerda la suya.
- **Decidido:** el máximo no pasa del de hoy, que está validado, y la normal es idéntica a la de hoy, bit a bit. Ancho del trazo de noche, en px, con presión 0,2, 0,5 y a fondo: fina, 7, 13 y 20; normal, 23, 53 y 88; gruesa, 55, 70 y 88. Son dos fracciones del recorrido de cada material (fina, de 0 a 0,2; normal, de 0 a 1; gruesa, de 0,5 a 1).
- **Decidido:** la punta solo entra en `_measure()` de `musical_stroke.gd`. El audio sigue leyendo la presión sin tocar (`update_sound()`), y la carga, cuánto cubre, depende solo de ella: fina y apretada, densa y con fuerza; gruesa y suave, ancha y pálida. La goma y los matices siguen el ancho que se ve.
- **Decidido:** la presión solo se oye mientras se pinta, como hoy; al levantar el lápiz, todos los trazos vuelven a la expresión de reposo.
- **Interfaz:** una fila con tres muestras en la caja que abre la gota (`paint_box.gd`), cuyo tamaño en la barra dice qué punta lleva. Solo para las cuatro herramientas musicales y el Grafito.

**«Grafito», el lápiz mudo:** la sexta herramienta de Paisaje, al final de `LandShape.Tool`.
- **Decidido:** se llama «Grafito» («Lápiz» es el clarinete, y «Línea» sugiere una recta).
- **Decidido:** escala de grosores propia y fina, para bocetar y perfilar, no la de los pinceles musicales. De partida, ancho en px del roce a fondo: fina, de 1 a 3; normal, de 1,5 a 7; gruesa, de 4 a 14. A ajustar con la Wacom.
- Trazo seco con grano fijo, sin aguada, Bloom ni partículas. La presión decide el ancho y lo oscuro que queda; la velocidad, nada. Un toque deja un punto.
- **Decidido:** la goma lo borra por tramos, como a los trazos musicales: una marca por punto, con Deshacer y Rehacer. Se hace ya porque ninguna cinta grabada tiene Grafito; más tarde obligaría a subir `DRAWING_VERSION`.
- **Decidido:** cada pasada de goma por el paisaje se queda con lo primero que toca. Si en ese primer contacto hay Grafito a la vista en cualquier parte del círculo de la goma, la pasada solo recorta Grafito; si no, se lleva formas enteras, como hoy, y no toca las líneas. Así, corregir una línea sobre una colina no borra la colina.
- Queda debajo de la música y admite simetría.
- Límite propio (unas 256 líneas, por medir), aparte de las 64 formas. Se pinta como malla directa: hoy cada forma gasta su propia textura.
- Ojo: varias cosas dan por hecho que hay cinco herramientas, o que lo que no es mancha, cielo ni hierba es un contorno relleno (`_grow()`, `_draw_one()`, `_touches_one()`, el shader y `Icon.BLOT + id` en `toolbar.gd`).

**Archivo de obra:** se guardan la punta de cada trazo y la del Grafito, en el estado final y en la cinta. `FORMAT` pasa a 2; en las obras de formato 1 falta el dato y se lee como punta normal. `DRAWING_VERSION` no cambia.

**Barra:** con el Rehacer del 16a, en Paisaje ocupa unos 1117 px de 1152, y el Grafito añade 40. Se oculta «Al tocar» en Paisaje, donde no hace nada.

**Tests sin ventana:**
- `grosor` (grupo nuevo): las mismas muestras con las tres puntas dan al motor las mismas órdenes, fotograma a fotograma; la normal mide lo mismo que hoy.
- `paisaje`: el Grafito no hace ninguna llamada al puente; presión, punto suelto, goma, simetría y límite.
- `obras` y `cinta`: guardar, abrir y repetir con puntas y Grafito, y abrir una obra de formato 1.
- `trazos`: la barra cabe en 1152 px en sus tres modos.
- Al final, una pasada con ventana: las puntas nuevas y el grano, en papel y de noche.

**Para más adelante:** que un trazo conserve al soltarlo la fuerza con la que se pintó. Cambia el sonido validado: iría en un slice aparte, con A/B de oído.

#### La goma de los trazos, igual en cada repetición

**Completado y probado con la Wacom.** Lo que se llevaba la goma en un trazo musical dependía del ritmo de los fotogramas, porque el ancho junto a un corte se rehacía una vez por fotograma. Ahora se mide antes de cada toque.
- **Decidido:** `DRAWING_VERSION` sube a 2. Una cinta anterior puede repetirse con algún corte un punto (8 px) distinto; abrir la obra no cambia nada.

### Slice 17 — «La gran ola», obra de prueba

La primera de las obras históricas de ejemplo: la estampa de Hokusai con el preludio en mi menor de Chopin (op. 28 n.º 4), ambos de dominio público. No puede llevar progresiones del pack.

- **Decidido:** la pinta un script.
- **Decidido:** dos piezas separadas.
  - **Datos musicales:** una lista de eventos tipo MIDI, con tiempo, nota, duración, velocidad y acorde activo. No saben nada del dibujo.
  - **Traductor:** convierte esos eventos en trazos. El mismo formato servirá después para dibujar con MIDI.
- **17a, completado y aprobado de oído:** los datos, el motor y el arreglo (`CLAUDE.md`).
  - **Decidido:** la conversión a relativas al acorde se hace en el hilo de control, al preparar la escena.
  - **Fuente:** Mutopia n.º 921 (edición Peters de Scholtz, 1900), dominio público. El `.mid` no se versiona; el `.chroma-piece`, sí. Para rehacerlo hay que volver a bajarlo: `https://www.mutopiaproject.org/ftp/ChopinFF/O28/Chop-28-4a/Chop-28-4a.mid`.
  - **Lo que no recoge del MIDI:** los cambios de tempo (un tempo por escena) y los reguladores dentro de una nota.
  - **Decidido, el arreglo:** clarinete, viola y cello escritos, con la cuerda en notas largas y el clarinete por delante también en el clímax. Arpa y celesta quedan libres. Se comparó con otro que llevaba el pulso de las corcheas en el arpa.
  - **Descartado:** repetir en viola y cello las 500 corcheas del piano. Enteras sonaban a órgano; al 70 %, a acordeón.
- **17b, terminado (2026-12-27), aprobado de vista y de oído como prueba de concepto:** puente, capas, traductor y cuadro. Lo que sigue es el diseño, y así se ha hecho; el resumen está en `CLAUDE.md`. Los beats son los del reloj; los segundos cuentan ya sin el silencio inicial, a 1,25 s por beat.
  - **Puente:** `load_scene()` ya lee el `.chroma-piece`. Falta `get_scene_notes(id)` (papel, beat en la pieza entera, duración, MIDI, velocidad, fundamental y si es nota del acorde) y que cada escena diga qué papeles están escritos. También, exportar a `.wav` desde una partitura de la cinta: «Guardar» exporta la foto del lienzo terminado.
  - **Obra (`work.gd`):** `write_scene()` ya conserva las notas; falta probarlo con una obra guardada y reabierta. Al abrirla, `load_scenes()` no debe sumar la pieza a las progresiones de su bioma: saldría desde la tira.
  - **Una capa por papel escrito (`layer_pool.gd`):** si ya la tiene, `_can_open()` dice que no y el trazo se une, esté donde esté. Los papeles escritos los fijan la escena en el lienzo vivo y `reel.gd` en las repeticiones, para que las dos repartan igual.
  - **Silencio inicial:** al entrar con el reloj parado, el reloj empieza en el beat de la primera nota escrita (el 3). Se adelanta la posición en muestras, no el origen: así los compases no se mueven y no hay beats anteriores al ancla. Al volver de la B a la A, el silencio sigue. `ScoreRecorder`, `OfflineRenderer` y `reel.gd` tienen que empezar en el mismo beat.
  - **Un solo lápiz:** la cinta no admite dos gestos a la vez. Clarinete, viola, cello y paisaje se turnan dentro de cada compás, con 3 o 4 gestos en 5 s. Cada trazo resume las notas de su compás: la altura ondula la curva guía y la velocidad da la presión.
  - **Dos archivos:** `score_painter.gd` convierte notas y guías en gestos, sin saber qué cuadro es; `great_wave.gd` pone las guías, los colores y el orden.
  - **Quién pinta qué:** clarinete (lápiz), el contorno, la cresta y las garras; viola (acuarela), el cuerpo de la ola en tres azules; cello (carbón), el horizonte, los senos oscuros y la base del mar; paisaje mudo, el cielo, el Fuji y las barcas; arpa (gotas), las salpicaduras de la cresta; celesta (gotas claras), la espuma de las garras. Sobre «Papel» pergamino y con las tintas de Ambient. En papel no hay pigmento blanco: la espuma es azul muy claro y papel sin pintar.
  - **Arpa y celesta contenidas:** la celesta desde el segundo 0 sonaba a caja de música, y con su nivel normal el arpa tapaba al clarinete. En «Equilibrio», el arpa va a 0,5 y la celesta, de partida, a 0,6 y con trazos lisos. Los trazos de cada una empiezan cerca de su ancla, para que sea una sola capa.

    | Momento | Beat del reloj | Segundo |
    |---|---|---|
    | Clarinete, cello y viola, los tres dentro de la anacrusa | 3 a 4 | 0:00 |
    | Arpa: se pinta, y suena | 28 a 39 (A, compás 8) | 0:31 a 0:45 |
    | Arpa | 65 a 91 (B, beats 13 a 39) | 1:18 a 1:50 |
    | Celesta: se pinta, y suena | 66 a 71,5 (B, beats 14 a 19,5) | 1:19 a 1:26 |
    | Celesta | 76 a 81 (B, beats 24 a 29) | 1:31 a 1:38 |
    | Último gesto, como muy tarde | 88 | 1:46 |
    | Acordes finales, sin arpa ni celesta | 96 a 104 | 1:56 a 2:06, más 4 s de cola |

  - **Cómo callan: tramos en la pieza, no goma.** El `.chroma-piece` dice en cada sección cuándo toca un papel que improvisa, por ejemplo `play harp 28 11`. Un papel con algún tramo calla fuera de ellos; sin ninguno, improvisa siempre, como ahora. `follow_mask()` combina el tramo con la máscara del trazo, y `write_scene()` los conserva. Los trazos quedan enteros, a media luz mientras callan, y no hay ningún gesto al acabar un tramo. A y B tienen los suyos, así que la obra terminada también respeta la tabla al pulsar Play. Sin tramos, idéntico bit a bit.
  - **Descartado, huecos de goma:** lo borrado deja de verse, y la celesta habría perdido unas tres cuartas partes de su espuma. En el vídeo se vería pintar y borrar, y la máscara es la misma para A y para B.
  - **El beat 88 es el límite:** `reel.gd` deja 16 beats de obra terminada y redondea a vueltas enteras; un gesto posterior haría que la repetición durase dos.
  - **Entrega:** `gran_ola.chroma-obra`, `.wav` y `.mp4` en `out/`. El `.mp4` y la miniatura necesitan ventana y van en un script aparte.
  - **Tests sin ventana:**
    - `dsp_test`, grupo `pieza`: la primera nota suena al empezar y el silencio sigue en la segunda vuelta; arpa y celesta solo suenan en sus tramos, también en la segunda vuelta; nada depende del bloque y las huellas anteriores no cambian. La comprobación que hoy exige empezar en silencio hay que adaptarla.
    - `audio_bridge_check.gd`: las 213 notas en su beat, guardar y reabrir sin perder notas ni tramos, y exportar desde la cinta.
    - Lienzo, grupo `pieza`: una sola capa por papel escrito con trazos lejanos, tras goma, Deshacer, Rehacer y reabrir; sin pieza, el reparto de siempre.
    - Lienzo, grupo `ola`: mismas notas, mismos gestos; ninguno se solapa, se sale del lienzo ni pasa del beat 88; límites de trazos y formas; y la repetición da la misma obra.
- **17c, completado y probado con la Wacom (2026-12-27).** El resumen está en `CLAUDE.md`. Primero, tres retoques en `great_wave.gd`:
  - **Remeros (`_rowers`):** quitar la línea ondulada continua de las barcas. Dejarlas limpias o con toques sueltos.
  - **Garras (`_claws`):** suavizar el zigzag continuo, para que no parezca una sola línea mecánica antes de la espuma.
  - **Celesta:** revisar o bajar ligeramente su presencia en la segunda entrada (~1:32 a 1:38, beats 76 a 81), donde queda un poco expuesta.
- **17c, después de los retoques:** la última hoja del cuaderno, protegida: con su autor en lugar del día, sin poder arrancarse, y pintar encima guarda una copia. **Decidido:** se abre pintándose sola, en «Volver a ver».
  - **Lo que cambia en el sonido:** cada garra es ahora un trazo que se une al clarinete y le da su acento, así que en la B queda como mucho 0,6 dB más fuerte.
- **17d, completado y probado con la Wacom (2026-12-27): las gotas suenan al momento.** Antes, al pintar con arpa o celesta encima de «La gran ola» no sonaba nada hasta llegar a un tramo `play`. El resumen está en `CLAUDE.md`.
  - **Decidido:** por instrumento, y deducido de una marca en el trazo (`free`). Si se borran o deshacen todos los marcados, vuelven los tramos.
  - **Descartado, quitar las líneas `play` de la copia:** sería otra escena; cambiarla en marcha reinicia la pieza, y al repetirla las gotas originales sonarían libres desde el principio.
- **Decidido, dos modelos para el cuaderno histórico:**
  - **Partitura literal:** «La gran ola» con Chopin. Las notas están escritas y modulan las curvas guía del dibujo.
  - **Generativo:** otras obras, como Van Gogh con Beethoven, podrán ir sin partitura. La posición real de los trazos en el cuadro decide lo que suena sobre los acordes de la obra.
- **Si convence, para las demás (propuesta, sin decidir):** «La noche estrellada» con el Claro de luna de Beethoven, los nenúfares de Monet con el preludio en do de Bach, y un jardín con el canon de Pachelbel. Irían en la última hoja del cuaderno, con su autor en lugar del día, sin poder arrancarse, y pintar encima guardaría una copia.

### Slice 18 — Obras en ventanas de otro tamaño

Completado (2026-12-27) y probado con la Wacom. Solo Godot. Antes el lienzo y la ventana eran lo mismo (`get_viewport_rect()`): una obra de 1152 x 648 se abría pegada arriba a la izquierda en una ventana mayor y se cortaba en una menor.

- **Idea:** separar dos cosas.
  - **`canvas`:** el tamaño propio de la obra. Se fija con el primer gesto y no cambia. Trazos, simetría, paisaje, goma, cinta y archivo siguen en estas unidades. Con el lienzo vacío y nada que deshacer ni rehacer, sigue a la ventana, como ahora.
  - **`view`:** lo que se ve en la ventana, en unidades de la obra, con los márgenes: puede haber coordenadas negativas o mayores que `canvas`.
- **Encaje:** escala uniforme `min(ventana / (canvas + room))`, centrada. Sin nada en los márgenes es `min(win_w / work_w, win_h / work_h)`. A escala 1, la transformación es la identidad exacta y todo queda como antes.
  - Un solo `canvas_transform` en cada `Viewport` mueve a la vez trazos, cursor y guías. No afecta a los `CanvasLayer`: ni la barra ni los paneles escalan.
  - La misma cuenta, a partir del `get_visible_rect()` de su `Viewport`, sirve para el lienzo vivo, «Volver a ver», el vídeo y la hoja de noche.
- **Fondo:** llena toda la `view`, sin bandas, con el mecanismo que ya usa el vídeo (`_detail`, píxeles por unidad). El grano escala con la obra. Se recompone para la ventana: en Colinas, el horizonte puede correrse un poco respecto a lo pintado si cambia la proporción. El origen de las transiciones llega de la barra en píxeles de ventana, y hay que pasarlo a unidades de la obra también en la cinta.
- **Entrada:** `stylus_input.gd` no se toca. `main_canvas.gd` convierte posición y velocidad a unidades de la obra, sin recortar: no hay muros en los márgenes.
- **Sonido:** a `dsp_core` no llegan coordenadas, sino paneo, registro y motivo, ya acotados. Se asegura con tests en los márgenes. No se acota punto a punto: cambiaría obras ya grabadas con puntos fuera de la ventana.
- **`room`, lo pintado en los márgenes:** cada trazo o forma que se sale de `canvas` guarda cuánto margen necesita, contando las copias que se veían y nada que no se viera. Es opcional en el archivo, como `free`. El de la obra es el mayor de los que siguen vivos, e **igual a ambos lados**.
  - Al ser simétrico, el centro no se mueve, la vista no salta mientras se pinta y los ejes de la simetría siguen en su sitio.
  - Al reabrir en otra pantalla se encaja `canvas + room`: nada se recorta, y la obra se ve algo más pequeña. Si se deshace o se borra entero, el margen desaparece.
  - No vale deducirlo de los puntos: las obras antiguas pueden tener puntos o copias a 8x fuera de la ventana que nunca se vieron.
- **Goma, puntas, matices y empuje:** miden en unidades de la obra. Crecen o encogen en pantalla con ella, y el cursor marca justo lo que borra.
- **Simetría:** el centro es siempre el de `canvas`, que coincide con el de la ventana. Las guías llegan hasta los márgenes.
- **Paisaje y Grafito:** la geometría no depende de la ventana; si no, la goma no se llevaría lo mismo en cada repetición. Solo `area()` se recorta a la `view`. Las colinas ganan un faldón aparte, siempre el mismo, para llegar al borde de la ventana: el contorno dentro de `canvas` no cambia. Las máscaras se rehacen al redimensionar, como ahora.
- **«Volver a ver»:** la cinta no cambia. La repetición usa el `canvas` y el encaje del lienzo vivo, y se ajusta si la ventana cambia mientras se ve.
- **Vídeo y miniatura:** la salida conserva siempre su formato, el que da `canvas` (el de hoy). Dentro se encaja `canvas + room` con escala uniforme y centrada, sin deformar, y el fondo llena lo que sobre. El margen pintado nunca cambia las medidas del vídeo. Sin `room`, igual que hoy.
- **Cuaderno:** la miniatura vuela hasta el encaje real, en vez de recortarse para llenar la pantalla.
- **Versiones:** no suben `FORMAT`, `DRAWING_VERSION` ni `kSoundVersion`. La cabecera guarda `canvas` desde el Slice 15. `gran_ola.chroma-obra` no se rehace. Una obra que ya se volvió a guardar pegada a la esquina de una ventana mayor se abrirá así: es el tamaño que quedó escrito.
- **Riesgo:** en ventanas mucho menores que la obra, los trazos finos podrían verse rotos. Mirado con capturas: a la mitad y a un tercio siguen enteros.
- **Archivos:** `painting.gd`, `canvas_background.gd`, `landscape.gd`, `land_shape.gd`, `musical_stroke.gd`, `mirror_guides.gd`, `main_canvas.gd`, `work.gd`, `snapshot.gd`, `work_keeper.gd`, `work_cover.gd`, `replay.gd`, `film.gd` y `notebook.gd`. No cambian `reel.gd`, `dsp_core` ni el puente.
- **Tests:** grupo nuevo `ventana`, con ventanas mayor, menor, 4:3 y ultrapanorámica: márgenes, guardar y reabrir, goma, 8x, colinas, repetición, medidas del vídeo y redimensionado en vivo. Después, todos los grupos, con GPU los de siempre, y `video_check.gd`. En `rehacer`, la comprobación de la colina en otra ventana (`land.resize`) hay que adaptarla.

### Slice 19 — Trazos de arco

El sonido se excita mientras se arrastra el lápiz y se suelta al levantarlo. Un trazo es una voz, para construir acordes nota a nota.

**Decidido:**
- **Gesto grabado:** calla al levantar el lápiz y vuelve en su mismo beat, cada vez que vuelve su sección, con su presión y su duración.
- **Notas:** la altura (Y) elige la nota y el color, qué notas hay. Paso ligado, sin glissando libre, con histéresis en las fronteras. X sigue siendo el paneo.
- **Excitación:** la presión sostiene y modula el sonido, sin tener que mover el lápiz. La velocidad del lápiz no entra.
- **Forma de tocar:** se elige en la caja de la gota, para cello, viola y clarinete.
- **Capas:** una compartida por papel, con polifonía interna.

#### Slice 19a — Motor

**Completado (2026-12-28) y aprobado de oído.** Solo `dsp_core` y solo cello. El resumen está en `CLAUDE.md`.

#### Slice 19b — Puente, cinta, exportación y lienzo

**Completado (2026-12-28) y probado con la Wacom.** Tres pasos, cada uno en su commit. El resumen está en `CLAUDE.md`.

**Elegirlo y verlo:**
- **Caja de la gota:** fila «toque», debajo de «punta», con dos muestras dibujadas, **bucle** (lo de siempre) y **arco**. Solo sale con Carbón/Tiza (`can_bow()`), y la herramienta lo recuerda. Con el arco puesto, la gota de la barra lleva un hilo cruzado y el aviso dice «Carbón · arco».
- **Dibujo:** hebras largas y paralelas, como cerdas, que la presión junta: de noche, hilos de luz; en papel, carbón peinado.
- **La vuelta:** solo se enciende el trazo que suena, no toda la capa. Una luz recorre la pincelada por donde iba el lápiz en ese beat, con la fuerza de su presión; en papel, la tinta se humedece a su paso y se seca detrás. Se deduce del beat de la sección, que el puente tiene que dar.

**Capa:**
- Una sola para todos los arcos, aparte de las 3 del cello normal y sin tocar las ranuras reservadas de `layer_pool.gd`. Si no hay ranura libre, o ya hay 64 arcos (`kMaxBowStrokes`), el trazo no entra y parpadea el contador.
- **Simetría:** se dibujan las copias, pero es una sola voz, en el centro, sin apertura ni voz espejo.
- **Matices y empuje:** son de la capa, así que el Agua de un arco moja todos los arcos.
- No esperan a los tramos (`play`) de una pieza y no llevan la marca `free`.

**En vivo:**
- Cada muestra del lápiz va a `bow_hand()` (`std::atomic`): altura (`1 - y / canvas.y`, en unidades de la obra y sin el suavizado del dibujo), presión y paneo. El color se manda al apoyar. Histéresis y permanencia ya están en el motor; `stylus_input.gd` no cambia.
- **Toque quieto:** si dura más de 0,25 s cuenta como trazo, aunque no llegue a `MIN_LENGTH`, y deja una mancha corta.
- **Comprobado con la Wacom:** Godot avisa de los cambios de presión con el lápiz totalmente quieto, unas 130 veces por segundo.

**Grabar el gesto, a cadencia fija:**
- Un punto cada 1/30 s, pase lo que pase con los fotogramas: el mismo gesto da los mismos puntos a 60, 144 o 240 Hz. Entre dos muestras del lápiz se interpola en cada instante de la rejilla. Además, siempre van el punto de apoyar y el de levantar.
- Es tiempo, no beats: el paso en beats sale del tempo (`bpm / 60 / 30`).
- Los 128 puntos de `BowStroke` (2 KB) dan 4,3 s sin perder ninguno. En un trazo más largo, `add()` olvida los que menos se echan en falta, así que guarda su forma y no se corta.
- Solo se graba así; en vivo, la mano sigue yendo muestra a muestra. En el paso 1, un test compara el ataque en vivo con el grabado: 33 ms no pueden ablandar el mordiente. Si lo ablandan, se afina la rejilla al principio del trazo, no en todo él.

**El beat de un arco (`start_beat`):**
- Es el de su sección en el instante de apoyar el lápiz, y ya no se mueve.
- **Con el reloj parado,** es el beat en el que está detenido: en una pieza escrita, el de su primera nota. Dentro del trazo, el tiempo corre al tempo de la escena. Todos los que se pinten en la misma pausa comparten beat: así se construye un acorde nota a nota.
- Al dar a Play suenan desde su principio, sin esperar a la vuelta siguiente. Lo de no repetir lo recién tocado (`lifted`) vale solo para lo pintado en marcha: en pausa, `Engine::set_bow()` limpia esa marca.
- Si se da a Play o a Pausa con el lápiz apoyado, ni el beat ni la duración cambian.

**Cinta, obra y sonido exportado:**
- **Un solo dato:** el gesto medido (sección, beat y puntos, con el sitio de cada uno en la pincelada) va igual en el trazo y en su toma. Al repetir se usa ese dato; no se vuelve a medir.
- **Cinta:** con el lápiz quieto, la toma sigue guardando muestras a la misma cadencia. Si no, `_squeeze()` lo tomaría por un rato muerto.
- **«Volver a ver» y vídeo:** el arco suena al pintarse y después vuelve en su beat. Como la cinta quita compases, al pintarse puede caer sobre otro acorde que en directo. `ScoreRecorder` escribe la mano con los beats del gesto, no a los pasos de la repetición.
- **`.wav` (`snapshot`):** todos los arcos desde el principio, cada uno en su beat.
- **Goma:** la `phase_mask` de un arco va por tiempo: calla los instantes en los que el lápiz pasó por lo borrado. Hace falta `Engine::set_bow_mask(slot, mask)`: volver a mandar el gesto entero cortaría la nota con cada toque.
- **Deshacer y Rehacer:** con el historial de siempre. Un arco deshecho o borrado entero libera su sitio en el motor.
- **Cola:** de 64 a 256 órdenes, porque abrir una obra o deshacer la papelera puede mandar 64 arcos de golpe. Los gestos van en slots fijos, como las escenas; `bow_hand()`, nunca por la cola.
- **Versiones:** `kSoundVersion` y `DRAWING_VERSION` no suben. `FORMAT` es 3 **solo en las obras con arcos**; las demás se siguen escribiendo en 2. Una app anterior tiene que rechazarlas, no abrirlas mal. «La gran ola» no se rehace.

**Pasos:**
1. **Motor y puente (hecho):** `set_bow_mask`, cola y slots, `Score`, `OfflineRenderer`, `ScoreRecorder`, `snapshot` y los métodos del puente, con tests. Nada visible.
2. **Lienzo y obra (hecho):** la caja, el dibujo, la capa, la grabación, la goma, Deshacer, la cinta y el archivo.
3. **La vuelta y el tacto:**
   - **La vuelta (hecha y probada con la Wacom):** la luz que recorre el trazo y la tinta que se moja a su paso. En papel, su contraste se queda como está.
   - **La presión (hecha y probada con la Wacom):** saturaba pronto; ahora el fuerte se guarda para el final (`weight()`, en `bow_voice.h`).
   - **El punto nasal del registro medio-agudo a solas:** probado con la Wacom, se queda como está.

#### Slice 19c — Bucle de los arcos y orden del paisaje

**Completado: diseño del 2026-12-28, aprobado de oído y probado con la Wacom.** Fue antes del 20b, en dos commits: primero el bucle y después el orden del paisaje.

**Bucle de 1, 2 o 4 compases, para arcos y gotas sueltas:**
- **Ciclo:** el menor de 4, 8 o 16 beats en el que cabe el gesto; si dura más, 8, 16… compases, entero. Se deduce del beat de su último punto: `FORMAT` no sube.
- **Margen:** en los arcos, 0,25 beats de más no pasan al ciclo siguiente, y esa cola se suelta al volver a empezar. En las gotas no hay margen: se perdería la última nota.
- **Dónde:** en el punto del compás en el que se tocó, a su velocidad y con silencio el resto, en A y en B, con el acorde vigente. La rejilla empieza con cada vuelta de la pieza; si el ciclo no cabe en una, con las que hagan falta. En el Chopin (26 compases) se reajusta en cada vuelta.
- **`lifted`:** calla solo la pasada en la que se tocó. Si el gesto se ha pasado un poco del ciclo, la siguiente ya ha empezado y entra en rampa.
- **La vuelta:** `Bow.since_start()` y `Engine::follow_bows()` hacen la misma cuenta. La tinta tarda 2,6 beats en secarse, así que el shader conoce dos pasadas: la de ahora y la anterior, que sigue secándose. No cambian el contraste, la curva de presión ni el timbre.
- **Lo ya pintado:** los arcos guardados suenan también con la regla nueva. Coinciden más a la vez, y el límite sigue siendo de 6. Sin arcos, idéntico bit a bit; `kSoundVersion` no cambia.

**Orden del paisaje:** fondo → cielo → colinas → mancha, hierba, silueta y Grafito, por orden de creación → trazos.
- La forma se inserta ya en su sitio de `Landscape.shapes`, que usan también la miniatura, «Volver a ver» y el vídeo. Mientras se dibuja se ve también en su sitio: con el paisaje lleno, 0,9 ms de GPU por fotograma en el PC.
- **Obras anteriores:** conservan su orden. Una marca en las tomas nuevas (`sorted`) distingue unas de otras al repetir la cinta: la bruma de «La gran ola» va pintada sobre el Fuji y tiene que seguir ahí. `DRAWING_VERSION` no sube.
- **Lo que se pierde:** una colina ya no tapa una silueta, una mancha ni un boceto a Grafito.

**Tests:** `arcos`, `pulso`, `vuelta`, `paisaje` y `ola`, y un render nuevo para aprobar de oído.

#### Slice 19d — Apagar y encender trazos

**Completado: diseño del 2026-12-28, probado con la Wacom.** Fue antes del 20b, en dos commits: primero el motor y el puente, y después el lienzo. El resumen está en `CLAUDE.md`.

- **Gesto:** un toque corto y quieto en Deformar (menos de 0,25 s y 8 px), con su botón o con Espacio, o un clic corto del botón derecho o lateral. Mantenerlo sigue deformando. La barra no crece.
- **En el motor:** una marca propia, por la cola, aparte de la máscara de la goma: a 0, esa máscara libera la capa o el sitio. El bucle se cierra como en un hueco y vuelve en rampa; el arco suelta su voz y conserva su sitio; la gota deja de pulsar y lo que resuena se apaga solo.
- **Un grupo de bucles se apaga y se enciende entero:** todos los trazos de la capa toman el estado contrario al del que se toca y **se atenúan, o se encienden, juntos en pantalla**. Arcos y gotas van de uno en uno.
- **Un trazo nuevo encima de un grupo apagado:** no hereda el estado.
  - `muted` es de cada trazo, no de la capa, y uno nuevo nace siempre encendido. La capa suena mientras le quede alguno encendido.
  - Se une a la capa con las reglas de siempre (`JOIN_DISTANCE`), así que **no abre otra ni gasta una de las 12**. Suena desde que se apoya el lápiz; los demás siguen apagados y tenues.
  - Solo los encendidos cuentan para la máscara, la densidad, la presencia, el paneo, los matices y la nota pedal. El registro, el motivo y el color siguen siendo los del ancla, aunque esté apagada, como al unirse a cualquier grupo.
  - En un grupo así, tocar uno apagado los enciende todos, y tocar el encendido los apaga todos.
- **Un grupo apagado conserva su capa,** y cuenta para las 12 y para las 3 de su papel.
- **Aspecto:** fantasma tenue, sin actividad ni vuelta. La goma lo borra igual, y al encenderlo sigue borrado lo que se borró.
- **Lo demás:** entra en Deshacer y Rehacer, en la cinta (un `Tape.Kind` nuevo, al final), en el `.wav` y en el vídeo. En el archivo, `muted` es opcional: si falta, está encendido.
- **Sin nada apagado:** idéntico bit a bit.
- **Decidido al escribirlo:**
  - Un trazo libre (17d) apagado deja de soltar a su instrumento, que vuelve a sus tramos.
  - Apagar algo en una obra de la app empieza su copia.
  - El empuje breve que da el lápiz durante el toque se ve, pero no queda en la cinta.
- **Con las 12 capas ocupadas:** un bucle nuevo siempre cabe, porque cada papel tiene su ranura reservada; un arco que no cabe no entra, y parpadea el contador.
- **Test `vuelta`, con ventana:** su comparación de noche entre el arco más apretado y el más flojo pedía 1,5 y fallaba al azar, también antes del 19d. Con los mismos granos, 1,40 de media antes y 1,52 después. Ahora pide 1,2; en papel sigue en 1,5.

### Slice 20 — Dibujar la melodía

**Completado: diseño del 2026-12-28, probado con la Wacom.** Fueron tres cortes, cada uno en su commit. Cómo ha quedado, en `CLAUDE.md`.

Cada toque del lápiz es una nota y, al arrastrar, suena cada cuerda que cruza el trazo. Es otro toque del pincel, en el lienzo de siempre, y aprovecha lo que ya hay de los trazos de arco: gesto grabado, vuelta en su beat, goma, cinta y archivo.

**Decidido:**
- **Instrumentos:** arpa y celesta, con Gotas/Puntos; con un pigmento claro, la celesta, como hasta ahora. Sus voces ya existen y no se tocan. El clarinete necesita antes un timbre soplado: queda fuera.
- **Notas:** la altura (Y) elige la nota y el color, entre cuáles, con la regla de los arcos (`bow_note()`): tierras, fundamental y quinta; cuerpo, la tríada; luces, también la 7.ª y la 9.ª. Se guarda la altura, nunca la nota. El gesto vuelve cada 4 compases (véase el 20b), así que la melodía **no se repite idéntica**: conserva el ritmo y el dibujo, y sus notas se adaptan al acorde vigente en cada vuelta, dentro de una sección y al cruzar de A a B. También cambia con la escena.
- **Ritmo:** en directo, el de la mano. Al volver, el trazo entero se acerca a la semicorchea más próxima y se corrigen tres cuartas partes del desvío. Dentro del trazo no se ajusta nada: un *glissando* conserva su forma.
- **Un solo lienzo:** convive con bucles y arcos. Los dos modos siguen en «Futuro, a discutir», en el roadmap.

**Tocar:**
- **Fuerza:** al apoyar el lápiz, la presión parte casi de cero, y una cuerda decide su fuerza en el ataque. La nota espera unos 20 ms, o a que se levante el lápiz si es antes, y sale con lo más que se haya apretado. El tiempo exacto se ajusta con la Wacom. En un cruce manda la presión de ese instante. La fuerza y el brillo son de cada nota, no de la capa.
- **Cruces:** las cuerdas se pulsan de una en una, con 12 ms como poco entre dos. Un salto rápido sale en abanico, nunca como un golpe. No hay permanencia (`kBowDwellSeconds`), porque se saltaría cuerdas.
- **Anti-rebote:** un temblor de la mano nunca pulsa dos veces. Los valores son de partida y se ajustan con la Wacom.
  - **Al tocar:** la nota la decide el sitio donde se apoya el lápiz, y mientras se espera la fuerza no cuenta ningún cruce. Un toque corto junto a una frontera da una sola nota.
  - **En la frontera:** para cruzar hay que pasarse de la mitad (`kBowStickiness`, 0,6 semitonos), y para volver, lo mismo hacia el otro lado.
  - **La misma cuerda** no se pulsa otra vez hasta pasados 60 ms dentro del mismo trazo. Dos toques seguidos sí la repiten.
  - **En un barrido:** si el abanico se retrasa más de 100 ms respecto al lápiz, se salta cuerdas de en medio, en vez de amontonarlas al final.
- **En horizontal** no cruza ninguna: la nota se queda resonando. Un acorde nuevo con el lápiz quieto tampoco pulsa nada. Para repetir una nota, se toca otra vez.
- **Resonancia:** levantar el lápiz no corta la nota; se apaga sola. Si entra un acorde al que no pertenece, la mano la apaga con suavidad.
- **Notas anticipadas:** una nota tocada a menos de media semicorchea de un cambio de acorde ya es del acorde nuevo, en directo y al volver. Sin esto, quien se adelanta un poco oiría una nota en directo y otra en la vuelta.
- **Cualquier toque cuenta,** por corto que sea: ya ha sonado. No se aplica `MIN_LENGTH`.

**Elegirlo y verlo:**
- **Caja de la gota:** la fila «toque» sale también con Gotas/Puntos, con dos muestras dibujadas: **bucle** (lo de siempre) y **suelto**. Cada herramienta recuerda el suyo. El aviso dice «Gotas · sueltas» o «Puntos · sueltos». Sin rejillas, líneas de altura ni nombres de notas.
- **Dibujo:** una gota por nota tocada, más gorda cuanto más fuerte. Entre ellas no hay nada: el hilo que puso el 20b lo quitó el 20c. Un toque es una sola gota. La punta cambia el tamaño, no el sonido. Las gotas se fijan al pintar: cambiar de escena no las mueve.
- **La vuelta:** cada nota eriza su gota (véase el 20c). Si el acorde o la escena son otros y la nota cae entre dos gotas, el pulso brota en ese punto del recorrido. Se deduce solo del sitio de la pieza, como en los arcos, así que vale hacia atrás y en el vídeo.

**Qué guarda el gesto:**
- **Lo mismo que un arco:** `{section, beat, points}`, medido una vez a 30 Hz, más `drops`: de cada gota pintada, el beat en el que el lápiz pasó por su cuerda, su sitio y su fuerza. El beat hace falta para callar justo la que se borra. `beat` ya va ajustado al pulso, y el primer punto lleva la fuerza con la que sonó el toque.
- **Lo recién tocado no suena dos veces:** si el ajuste lleva el trazo un poco hacia delante, su principio cae después de levantar el lápiz. La marca `lifted` tiene que cubrir esa vuelta entera.
- **En pausa:** suena al tocar y queda en el beat en el que está parado el reloj, sin ajustar. Varios toques en la misma pausa hacen un acorde; para una melodía hay que tocarla con la música en marcha, o arrastrar.

**Capa y voces:**
- Una capa para todas las gotas sueltas de cada instrumento, aparte de las de sus bucles y con las reglas de los arcos: no se queda con ranuras reservadas y, si no cabe, el trazo no entra y parpadea el contador.
- 6 notas sostenidas por capa, dentro de las 24 voces; una más apaga la más antigua. En el robo de voces cuentan como cualquier nota: no tienen la protección de los arcos, porque ya se están apagando.
- **Sitios:** `kMaxBowStrokes` pasa de 64 a 128, el máximo de trazos del lienzo, compartidos con los arcos. Si no, 64 toques agotarían también los del cello. En `audio_device`, los slots de gestos crecen igual.
- **Un arrastre es un solo trazo:** un barrido gasta 1 de los 128 y un sitio del motor, y se deshace y se rehace de una vez, por muchas gotas que pinte y notas que suenen.
- **Límite conocido:** cada toque suelto es también un trazo de los 128. Una melodía larga nota a nota gasta muchos; si con la Wacom se queda corto, los toques sueltos tendrían su propio límite, como el Grafito.
- No respiran, no esperan a los tramos (`play`) de una pieza y no llevan la marca `free`. «Equilibrio» las ajusta con su instrumento.

**Lo demás:**
- **Goma:** por instantes, como en los arcos (`Bow.mask()`). Una nota borrada no se pulsa; la que ya resuena se apaga sola. Una gota de un solo toque se va entera.
- **Deshacer y Rehacer:** con el historial de siempre, un toque o un arrastre entero cada vez.
- **Matices y empuje:** son de la capa, como en los arcos.
- **Simetría:** se dibujan las copias, pero es una sola nota, en el centro, sin apertura, voz espejo ni Eco mínimo.
- **Cinta y «Volver a ver»:** el gesto y sus gotas viajan en la toma; al repetir no se vuelve a medir. La primera vez suena con el ritmo de la mano y después, con el ajustado, igual que en directo.
- **`.wav` y vídeo:** el `.wav` lleva las notas desde el principio, cada una en su beat; el vídeo, lo que se ve en «Volver a ver».
- **Versiones:** `FORMAT` 4 en las obras con gotas sueltas, el mismo del 19d (véase «`FORMAT` 4»); con solo arcos sigue siendo 3 y, sin nada de eso, 2. `kSoundVersion` no sube. `DRAWING_VERSION` subió a 3 en el 20c, por la goma, y «La gran ola» se rehizo. `Touch` está en los archivos: el valor nuevo va al final.
- **Sin gotas sueltas:** idéntico bit a bit.

**Cortes,** cada uno en su commit, con sus tests y su prueba con la Wacom:

#### Slice 20a — Pulsar

**Completado y probado con la Wacom.**

`dsp_core` y el puente. Pulsar, cruzar cuerdas, resonar, adelantarse al acorde y volver ajustado al pulso. La cuenta de qué cuerda toca, dónde y con qué fuerza es una sola, en `dsp_core`; el 20b y el 20c la usan a través del puente.
- **Tests:** grupos `pulsar` (notas, cruces, anti-rebote con temblor en la frontera, barridos rápidos, fuerza, resonancia, cambio de acorde), `pulso` (ajuste, pausa y que nada suene dos veces) y `slice20a`, que escribe `test_slice20a_gotas.wav`; `audio_device_test` y `audio_bridge_check.gd`. Medir el coste con 128 sitios y con las 12 capas llenas.
- **Con la Wacom:** una escena de prueba aparte, sin tocar el lienzo, para ajustar la espera del ataque, la respuesta a la presión y los *glissandi*. De oído, el render y cuánto se ajusta al pulso.

#### Slice 20b — En el lienzo

**Completado y probado con la Wacom (2026-12-28).** Cómo ha quedado, en `CLAUDE.md`.

La fila «toque», las gotas, la capa, la grabación, la goma, Deshacer y Rehacer, la simetría, la cinta, el archivo y la exportación.
- **Ciclo base de 4 compases, decidido (2026-12-28):** con la regla del 19c, cada toque suelto es un bucle de 1 compás, y una melodía de varios compases hecha a toques se amontona en uno. En las gotas sueltas, el ciclo pasa a ser de 16 beats como poco; un gesto más largo sigue subiendo a 8, 16… compases. Los arcos no cambian: 1, 2 o 4.
  - Se cambia a la vez en `BowCycle` (`bow.h`) y en `Bow.cycle()` (`bow.gd`), los dos con `plucked`, y en los tests `arcos`, `pulso`, `vuelta` y `audio_bridge_check.gd`. `test_slice19c_bucle.wav` cambia con ello.
- **Tests:** grupo `gotas` del lienzo, con ventana también el dibujo; que un arrastre cuente como un trazo y un Deshacer; gotas sueltas en la pieza de `cinta`, `obras` y `rehacer`; una obra sin ellas se escribe igual que antes. `audio_bridge_check.gd`, con una obra guardada y exportada.
- **Con la Wacom:** pintar una melodía sobre los bucles, borrarla a trozos, guardarla y abrirla. Aquí se ve si los 128 trazos se quedan cortos.

#### Slice 20c — La vuelta

**Completado y probado con la Wacom (2026-12-28).** Aquí, el diseño aprobado, sobre un boceto animado, y sus números. Cada nota, al tocarla y en cada vuelta, eriza su gota como un ferrofluido: púas que oscilan y se recogen. También con otra escena, hacia atrás en la tira y en el vídeo.

**En reposo:**
- **Sin hilo entre las gotas:** ni en reposo ni en movimiento. Un barrido sigue siendo un solo trazo, con un solo Deshacer, y su recorrido se conserva porque de él salen los pulsos.
- **Gota:** en un barrido se estira un 13 % hacia donde iba el lápiz; un toque queda casi redondo (3 %). En papel, centro claro y saturado, pigmento hacia un lado y borde fino e irregular. De noche, núcleo vivo, velo, contorno encendido por un lado y halo corto (1,6 radios más 9 px).
- **Salpicaduras:** solo en notas fuertes, hacia un mismo lado: hasta 4 en papel y 3 de noche.

**El pulso.** `R`, el radio; `f`, la fuerza, de 0 a 1; `n`, las púas; `t`, segundos desde la nota. Donde hay dos valores, arpa y celesta:
- **Púas:** de 3 a 5 anchas en el arpa y de 7 a 10 finas en la celesta, más cuanto más aguda. `n` sale de la nota que da `list_plucks`, así que puede cambiar en cada vuelta. Se reparten por igual en el registro de cada una: Sol2 a La6 y La4 a Mi7.
- **Caída:** `tau = (0,46 o 0,27) · mix(0,85, 1,15, f)`. Dura `3,6 · tau`: de 1,4 a 1,9 s y alrededor de 1 s.
- **Vaivén:** `s = (1 - e^(-t/0,028)) · e^(-t/tau) · (q + (1 - q) · cos(2π · hz · max(t - 0,05, 0)))`, con `q = mix(0,50, 0,16, f)` y `hz` de 2,3 a 3,1 o de 4,6 a 6,2, según `n`, por `mix(0,9, 1,1, f)`.
- **Contorno:** el de la gota más `largo · |s| · (0,5 + 0,5 · cos(n·a + fase))^p`, con `p` 1,5 o 3,4. La fase es π cuando `s` es negativo: en el rebote salen por los huecos.
- **Largo:** en papel, `R · mix(0,55, 0,85, f) + 3` px; de noche, `R · mix(0,60, 1,05, f) + 4`. En la celesta, por 0,92.
- **Noche:** crestas brillantes en las puntas y núcleo encendido, con el resplandor pegado al contorno, sin halo que se abra.
- **Papel:** una sola masa de tinta, más oscura en el borde y las puntas, con un brillo húmedo. Al recogerse, un anillo capilar fino, desde `1,05 · tau` y durante `1,15 · tau`. Al acabar, el papel queda idéntico.
- **Tiempos en segundos,** como el sonido, no en beats como los arcos: a otro tempo vibra igual.
- **Barridos rápidos:** las púas de dos gotas pegadas se cruzan. Está aprobado; no se recortan.
- **Ojo:** en el boceto un mismo número da el radio y la fuerza. En Godot van aparte: la punta cambia el tamaño, no la vibración.

**Objetivo de coste, cumplido:** menos de 1 ms más de GPU con 128 trazos volviendo a la vez. Medido: 0,6 ms de noche y 0,2 ms en papel, como mucho.

#### `FORMAT` 4, compartido por el 19d y el 20b

- Sirve para los dos: `muted` en el trazo y su toma en la cinta (19d), y `drops` y el toque suelto (20b). Los dos están ya escritos. Son campos distintos y opcionales; una obra puede llevar uno, otro o los dos, y cada uno se lee por su cuenta. Si falta, vale lo de siempre: encendido y sin gotas.
- **Se escribe el menor que haga falta:** 4 si hay algo apagado (también si solo queda en la cinta) o gotas sueltas; 3 si solo hay arcos; 2 si no hay nada de eso. Los arcos tienen su propia constante, `WorkFile.BOWED`.
- **Condición:** que no se publique ninguna versión entre los dos cortes. Si se publicase con solo el 19d, no sabría leer las gotas, y el 20b tendría que ser el 5.

### Slice 21 — Toque continuo para la Acuarela/Spray y el Lápiz

**Completado: diseño del 2026-12-28, probado con la Wacom el 2026-12-29.** Fueron cuatro cortes, cada uno en su commit. Cómo ha quedado, en `CLAUDE.md`.

Eran los dos pinceles sin toque a mano en el lienzo. Los dos se tocan como el Carbón, con lo que ya hay de los Slices 19a a 19d: una voz por trazo, la presión sostiene, y el gesto vuelve cada 1, 2 o 4 compases y se puede borrar, apagar, guardar y volver a ver.

| Pincel | Instrumento | Toque | Registro | Voces a la vez |
|---|---|---|---|---|
| Carbón / Tiza | cello | arco, sin cambios | 36–64 | 6 |
| Acuarela / Spray | viola | arco | 50–84 | 4 |
| Lápiz | clarinete | soplo | 55–89 | 2 |

**Decidido para los dos:**
- **Límites:** 6 + 4 + 2, la mitad de las 24 voces. Lo continuo es lo último que se roba, así que el resto queda para bucles y gotas. `Bow.let_go()` cuenta por instrumento, como el motor.
- **Capas:** una por instrumento y toque, aparte de sus bucles y dentro de las 12.
- **Sus bucles no se tocan,** ni el timbre ni el dibujo.
- **Versiones:** `kSoundVersion` y `DRAWING_VERSION` no suben. `FORMAT` es 5 solo en las obras con estos trazos, también si solo quedan en la cinta: una versión anterior tiene que rechazarlas, no abrirlas mal.
- **GPU:** ni mallas ni pasadas nuevas. Como mucho, 0,3 ms más que hoy con 128 trazos, medido con `--only=coste`.
- **Al acabar la vuelta,** el papel queda idéntico, como en el cello.
- **Gotas sueltas para el clarinete: no.** Los trazos cortos con golpe de lengua ya dan el *staccato*.

**Cuatro cortes, cada uno con sus tests y su commit:**

1. **21a, viola frotada (`dsp_core`): completado y aprobado de oído (2026-12-28).** Cómo ha quedado, en `CLAUDE.md`.
   - `BowVoice` saca sus constantes a un `BowPreset`: el del cello, idéntico bit a bit (lo vigilan dos huellas nuevas en `dsp_test`), y el de la viola, con su propia tabla para igualar las notas.
   - **Timbre:** cálido y algo amaderado y nasal, de viola. Al abrir el corte respecto al cello, sin irse al brillo de un violín.
   - `test_slice21a_viola.wav`: notas sueltas, crescendo, frase, acorde de 4 y conjunto con el cello.
2. **21b, viola en el lienzo: completado.** La fila «toque» sale también con Acuarela/Spray.
   - **En reposo:** en papel, una aguada con 3 o 4 vetas anchas y suaves; de noche, un velo con pocos hilos anchos. El shader de noche no distinguía una herramienta de otra: tiene un aspecto propio.
   - **La vuelta:** en papel, la aguada se rehumedece: el borde se funde hacia dentro y vuelve al secar, con lo que ya hace una acuarela recién pintada (`fresh`). De noche, una onda de luz a todo lo ancho, más lenta que el hilo del cello.
   - Se hizo sin boceto, solo con capturas.
   - **Detalle conocido:** quedan motas oscuras en el pivote de los giros muy cerrados. Dado por bueno al cerrar el slice.
3. **21c, clarinete soplado (`dsp_core` y puente): completado y aprobado de oído (2026-12-28).** Cómo ha quedado, en `CLAUDE.md`.
   - Voz nueva (`blown_voice.h`): la presión es el aire, con golpe de lengua al apretar de golpe y 2 clarinetes a la vez.
   - `test_slice21c_soplo.wav`: notas sueltas, crescendo, frase ligada, *staccato*, *divisi* a 2 y conjunto con cello y viola.
4. **21d, clarinete en el lienzo: completado.** El toque se llama «soplo».
   - **Una nota que empieza ya a fondo, de noche:** abre el vaho con un arranque romo. Sale de las fórmulas del boceto y así está aprobado.
   - **Aspecto, decidido sobre boceto animado (2026-12-28): variante A, «Aliento», en papel; variante B, «Volutas», de noche.**
   - **Boceto:** animado y con las fórmulas exactas, que están ya en `ribbon.gdshaderinc`, `ink.gdshaderinc` y `stroke_deform.gdshader`. Se borró al cerrar.
   - **En reposo:** en papel, una línea nítida de grafito con un difumino leve; de noche, un hilo fino con un vaho tenue. La presión abre el vaho; la línea apenas engorda.
   - **Al sonar, en papel (A):** una nube de grafito pegada a la línea, que se abre a los dos lados y se recoge. Al acabar, el papel queda idéntico.
   - **Al sonar, de noche (B):** el aire se despega de la línea en jirones que se rizan, se van y se deshacen; no vuelven.
   - **También en directo:** el vaho sale bajo el lápiz mientras se dibuja, no solo en la vuelta, y se apaga a su paso al levantarlo. Los arcos del cello y la viola solo se recorren en la vuelta.
   - **Puntas redondas:** cada vértice lleva un dato más, cuánto le falta a la cinta para tener todo su ancho (`whole` en el boceto: 0 en la punta, 1 en el cuerpo). Sin él, un *staccato* sale en rombo. Además, una nota corta nunca es más ancha que larga.
   - **Apagado:** el aspecto fantasma del 19d, sin vaho.
   - **GPU, objetivo cumplido:** como mucho 0,3 ms más con 128 trazos. Medido: 0,02 ms más en el peor caso, y en los demás, menos que el bucle.
   - **Al portarlo:** de noche, el boceto usa la presión tal cual, y el shader de Godot recibe la carga (`_loads`). La cinta es mucho más ancha que la línea: la goma y los matices tienen que medir lo que se ve en reposo, no la cinta.
