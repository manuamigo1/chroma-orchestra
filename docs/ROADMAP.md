# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 10 — Dirección artística orgánica y nueva pantalla de inicio

Que la app parezca un cuaderno ilustrado a mano, no luces sobre negro.

- **Identidad principal:** papel con grano, lápiz y grafito, acuarela. Los trazos se mezclan de forma normal, como tinta sobre papel, y el fondo negro deja de ser obligatorio. Es el aspecto de los biomas de día y de tierra.
- **Biomas nocturnos:** conservan los shaders luminosos del Slice 9 donde encajen: Techno, Neo-Soul y el Jazz nocturno.
- **Pantalla de inicio:** un escenario vivo, con logotipo e identidad propia, en lugar de una rejilla de tarjetas sobre el vacío.
- **A revisar:** hoy los trazos suman luz (`blend_add`) y las paletas y el Bloom están pensados para fondo oscuro. Sobre papel hará falta otra mezcla y otra regla de contraste. La actividad por capa, el silencio inicial, la tira y los avisos se conservan.

### Slice 11 — Herramientas de paisaje y paleta cromática armónica

`dsp_core` y Godot. Separar el color del instrumento, para dibujar paisajes con libertad.

- **La herramienta decide el papel musical:**
  - Lápiz o sketch: línea melódica.
  - Spray o acuarela: acorde o colchón.
  - Carboncillo o tiza: bajo.
  - Pincel de puntos: chispas.
- **El color decide la armonía, siempre dentro del acorde activo:** de 12 a 16 colores por bioma, según su zona cromática y su luminosidad.
  - Oscuros: fundamental y quinta.
  - Medios: cuerpo del acorde.
  - Claros y vivos: tensiones (séptima y novena) y octava alta.
- **Límite:** el techo sigue en 24 voces. El colchón gasta varias por capa, así que el reparto se decide y se prueba en `dsp_core` antes de pasar a Godot.
- **A revisar:** hoy el color fija el instrumento, el patrón y qué trazos comparten capa (`layer_pool.gd`).
- **Estética:** el papel se nota en la forma y el gesto, no en menús ni nombres técnicos.

### Slice 12 — Efectos reales y visuales, en lugar de los remolinos

`dsp_core` y Godot. Efectos de verdad con aspecto dibujado a mano, que sustituyen al remolino básico.

- **Pinceles de inserción, sobre el trazo:** agua → reverb, eco → delay, temblor → vibrato o saturación.
- **Nodos de envío, en el lienzo:** conectados a los trazos con hilos a lápiz. Pueden acompañar a los pinceles o sustituirlos: por decidir.
- **Límite:** una única Reverb y un único Delay globales; por capa, solo efectos ligeros.

### Slice 13 — Suites A–A–B–A

Piezas de 16 a 24 compases.

- **Por qué:** superar el techo de los bucles cortos de 4 compases, sin fatiga auditiva.
- **Motor:** soporte multisegmento (`A–A–B–A`) en `dsp_core`.
- **Importador:** el script offline de Python empareja progresiones compatibles, del mismo género y tonalidad, para generar las suites.

## Ideas sin slice asignado

- **Otras herramientas:** modo espejo (simetría estéreo) o mover trazos ya pintados.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, 2 o 3 alternativas. Por ejemplo, cello en *pizzicato* frente a arco.
- **Más biomas:** el pack trae otros 12 géneros. Hoy se verían con una flor; cada uno necesitaría su criatura, su paleta y su tempo.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 10 a 13, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
