# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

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

### Slice 16 — Dibujo (próxima sesión)

Que dibujar sea más cómodo, sin cambiar cómo suena lo que ya hay.

- **Rehacer:** simétrico a Deshacer, para todo lo que Deshacer devuelve: trazos, goma, matices, paisaje y papelera.
- **Lápiz sencillo mudo:** una herramienta más en la sección sin sonido (paisaje). Un trazo limpio, sin partículas ni audio.
- **Grosor base por trazo:** se elige antes de pintar y es independiente de la expresión. La presión y la velocidad de la Wacom siguen modulando el audio igual, con cualquier grosor.
- **A resolver al planificarlo:**
  - Deshacer retira la toma de la cinta; Rehacer tiene que devolverla a su sitio, para que «Volver a ver» y lo guardado sigan cuadrando.
  - El lápiz mudo y el grosor van en el archivo de obra: al final de sus listas, sin reordenar nada, y las obras ya guardadas se tienen que abrir igual.
  - El grosor máximo del trazo y la curva de presión están validados: el grosor de hoy es el de partida.

### Slice 17 — «La gran ola», obra de prueba

La primera de las obras históricas de ejemplo: la estampa de Hokusai con el preludio en mi menor de Chopin (op. 28 n.º 4), ambos de dominio público. No puede llevar progresiones del pack.

- **Decidido:** la pinta un script.
- **Decidido:** dos piezas separadas.
  - **Datos musicales:** una lista de eventos tipo MIDI, con tiempo, nota, duración, velocidad y acorde activo. No saben nada del dibujo.
  - **Traductor:** convierte esos eventos en trazos. El mismo formato servirá después para dibujar con MIDI.
- **A resolver al planificarlo:**
  - Los patrones de capa nunca guardan notas MIDI absolutas (`CLAUDE.md`). Las notas de estos datos lo son, así que hay que decidir dónde se convierten en relativas al acorde.
  - Hoy la orquesta improvisa sobre los acordes: la armonía sería la de Chopin, pero no su melodía nota a nota.
  - El motor va en 4/4 y admite dos secciones de 16 acordes.
- **Si convence, para las demás (propuesta, sin decidir):** «La noche estrellada» con el Claro de luna de Beethoven, los nenúfares de Monet con el preludio en do de Bach, y un jardín con el canon de Pachelbel. Irían en la última hoja del cuaderno, con su autor en lugar del día, sin poder arrancarse, y pintar encima guardaría una copia.

## Futuro, a discutir

Nada de esto está decidido. Se habla antes de planificarlo.

- **Respuesta continua, tipo arco de cello:** el sonido se excita mientras se arrastra el lápiz y se suelta al levantarlo. Un trazo es una voz, para construir acordes nota a nota. Hoy un trazo pone en marcha un patrón, y los cercanos comparten capa.
- **Dibujar con MIDI:** el eje vertical, filtrado a las notas de la tonalidad o del acorde activo (*Scale/Chord Fold*). Usaría los eventos del Slice 17.
- **Dos modos de lienzo:** Modo Libre, de bucles y texturas, como hoy; y Modo Pieza, lineal, con MIDI.

## Ideas sin slice asignado

- **Otras herramientas:** mover trazos ya pintados.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, 2 o 3 alternativas. Por ejemplo, cello en *pizzicato* frente a arco.
- **Más biomas:** el pack trae otros 12 géneros. Hoy se verían con una flor; cada uno necesitaría su criatura, su paleta y su tempo.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
