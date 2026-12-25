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
- **Decidido:** la sección se nota en la luz del fondo y en un saltito de la criatura, sin letras ni barra de progreso. El recorrido de la pieza queda para la línea de tiempo del Slice 14.

### Slice 13b — Sala y presencia

Solo `dsp_core`. Que la orquesta suene en un sitio y con más cuerpo. Aprobado el 25 de diciembre de 2026.

- **Sala nueva:** una reverb con primeras reflexiones y modulación, en lugar de la actual, de tipo Freeverb (4 peines y 2 pasa-todo). Sigue siendo la única: el Agua entra por ella.
- **Orquesta más ancha:** cuidando que en mono, como en muchas tablets, no se pierda nada. La diferencia entre lado y centro es hoy de -10 a -14 dB; no se busca el -1 a -4 dB de los bucles de pop.
- **Transitorios mecánicos por nota:** arco, dedos y soplo. **Decidido:** sin textura continua de ruido de fondo por bioma.
- **Arco dinámico en `A A B B`:** que la intensidad crezca y se recoja a lo largo de la pieza.
- **Cómo se valida:** los tres primeros cambian sonidos ya aprobados, incluida la viola y sus huellas en `dsp_test`. Hace falta un render de antes y otro de después, y escucharlos, antes de dar por buenas las huellas nuevas.
- **Coste:** 12 capas con todos los matices gastan hoy un 6,8 % de un núcleo del PC. Falta medirlo en una tablet real.

**Para más adelante:**
- Aprovechar el margen de salida en tablet: hoy quedan unos 6 dB por debajo del limitador. Sin duplicar modos en la interfaz.
- Coro y percusión suave, sintetizados.

**Descartado:** usar audio de la carpeta Beatmaking. La referencia de timbres sigue siendo VSCO 2 CE (CC0).

### Slice 14 — Mezcla, línea de tiempo y exportación

`dsp_core` y Godot. Que una pieza se pueda equilibrar, volver a ver y sacar de la app. Cuánto dura una pieza lo decide el Slice 13.

- **Niveles por instrumento:** sin faders ni decibelios a la vista. Propuesta: tocar un color de la barra y arrastrar hace crecer o menguar su muestra, y con ella su volumen; arrastrar al mínimo lo calla. El nivel es un parámetro continuo más (`std::atomic`, suavizado por muestra), nunca un evento de la cola.
  - Si hace falta más detalle, un nivel por capa sobre el propio trazo, con el mismo gesto.
- **Grabar la pieza:** guardar los gestos con su beat (trazos, goma, matices, escenas y niveles), no el audio. Con la semilla de la respiración, la misma grabación da siempre la misma música.
- **Línea de tiempo animada:** la pieza vuelve a dibujarse sola mientras suena, sobre una tira de papel que se puede recorrer con el lápiz. Nada de pistas ni rejillas.
- **Exportar la mezcla:** `.wav` con el mismo `process()`, más deprisa que en tiempo real y con otro `Engine`, sin tocar el que suena. Opcional: un archivo por instrumento.
- **Exportar el vídeo:** la línea de tiempo fotograma a fotograma, con el audio exportado. *A decidir:* el formato y el codificador, y si en el móvil se hace en la app.
- **A revisar:** la licencia del pack de acordes antes de compartir piezas hechas con sus progresiones.

## Ideas sin slice asignado

- **Otras herramientas:** mover trazos ya pintados.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, 2 o 3 alternativas. Por ejemplo, cello en *pizzicato* frente a arco.
- **Más biomas:** el pack trae otros 12 géneros. Hoy se verían con una flor; cada uno necesitaría su criatura, su paleta y su tempo.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
