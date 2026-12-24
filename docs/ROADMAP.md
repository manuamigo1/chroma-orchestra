# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 9 — Lienzo y experiencia de uso

Solo Godot. Que el lienzo sea un lugar y que nada estorbe al pintar.

- **Fondos animados:** cada bioma tiene el suyo, acorde a su paleta. Acompañan sin competir con los trazos y diferencian la atmósfera de cada mundo.
- **Evolución de los trazos:** pasar del primer boceto a un acabado pictórico orgánico, a la altura de las criaturas. Caligrafía sensible a la presión de la Wacom, bordes vivos y materia propia de cada bioma.
- **Respuesta a la música:** el trazo refleja la actividad real de su capa. Por ejemplo, el clarinete se atenúa en sus descansos y la celesta chispea al disparar.
- **Tira plegada:** la tira de biomas se pliega sola para no quitar espacio de dibujo. Hoy se queda abierta al salir de la bienvenida.
- **Silencio al elegir:** elegir una criatura no pone nada en marcha. El sonido empieza al pulsar Play o al empezar a pintar.
- **Avisos discretos:** al pasar el lápiz sobre cada herramienta, una indicación breve de lo que hace, sin lenguaje técnico.

### Slice 10 — Roles por herramienta

`dsp_core` y Godot. La herramienta decide el papel musical, y se entiende al usarla.

- **Trazo = línea melódica:** una sola voz que canta.
- **Spray = acorde o colchón armónico:** una nube de color que suena como armonía sostenida.
- **Límite:** el techo sigue en 24 voces en total. El colchón gasta varias por capa, así que el reparto se decide y se prueba en `dsp_core` antes de pasar a Godot.
- **Estética:** nada de DAW. El papel se nota en la forma y el gesto, no en menús ni nombres técnicos.

### Slice 11 — Piezas más largas y combinables

Suites A–A–B–A de 16 a 24 compases.

- **Por qué:** superar el techo de los bucles cortos de 4 compases, sin fatiga auditiva.
- **Motor:** soporte multisegmento (`A–A–B–A`) en `dsp_core`.
- **Importador:** el script offline de Python empareja automáticamente progresiones compatibles, del mismo género y tonalidad, para generar las suites.

### Slice 12 — Más herramientas estilo Paint y expresividad

«Composición accidental».

- **Herramientas pictóricas:** explorar otras nuevas, además del spray, con un efecto musical intuitivo. Por ejemplo, modo espejo (simetría estéreo), veladura ancha o mover trazos ya pintados.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, añadir 2 o 3 articulaciones o patrones rítmicos alternativos por instrumento. Por ejemplo, cello en *pizzicato* frente a arco.
- **Más biomas:** el pack trae otros 12 géneros. Hoy se verían con una flor; cada uno necesitaría su criatura, su paleta y su tempo.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 9 a 12, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
