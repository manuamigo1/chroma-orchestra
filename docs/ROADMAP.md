# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 8 — Biomas por género y arranque por bioma

Una criatura por cada género musical.

- **Escenas propias:** *Alba*, *Bruma*, *Marea* y *Constelación*, que eran de prueba, desaparecen de la tira visible. *Brasas* se mantiene solo como respaldo interno invisible, para `ctest` y para cuando la carpeta `Documents\Chroma Orchestra\scenes` esté vacía.
- **Criaturas:** ampliar la familia de personajes gorditos estilo Nintendo con ojitos, dormidos en reposo y despiertos al sonar. Cada género importado tiene su criatura, su bioma y su paleta.
- **Cambiar de progresión:** tocar una criatura ya despierta salta a otra progresión distinta del mismo género en la siguiente frontera de compás.
- **Entrada a la app:** al abrir Chroma Orchestra, lo primero es elegir bioma o criatura, antes de empezar a pintar. Es una bienvenida orgánica y limpia, a pantalla completa o superpuesta al lienzo, sin menús técnicos.

### Slice 9 — Estética definitiva de los trazos y texturas ligadas al bioma

- **Trazos:** pasar del primer boceto a un acabado pictórico orgánico, a la altura de las criaturas. Caligrafía sensible a la presión de la Wacom y bordes vivos.
- **Respuesta a la música:** el trazo refleja la actividad real de su capa. Por ejemplo, el clarinete se atenúa en sus descansos y la celesta chispea al disparar.
- **Texturas del bioma:** tanto el fondo del lienzo como la materia de los trazos reflejan el bioma elegido, acompañan a su paleta y diferencian la atmósfera de cada mundo.

### Slice 10 — Piezas más largas y combinables

Suites A–A–B–A de 16 a 24 compases.

- **Por qué:** superar el techo de los bucles cortos de 4 compases, sin fatiga auditiva.
- **Motor:** soporte multisegmento (`A–A–B–A`) en `dsp_core`.
- **Importador:** el script offline de Python empareja automáticamente progresiones compatibles, del mismo género y tonalidad, para generar las suites.

### Slice 11 — Más herramientas estilo Paint y expresividad

«Composición accidental».

- **Herramientas pictóricas:** explorar otras nuevas con un efecto musical intuitivo. Por ejemplo, aerógrafo o esporas, modo espejo (simetría estéreo), veladura ancha o mover trazos ya pintados.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, añadir 2 o 3 articulaciones o patrones rítmicos alternativos por instrumento. Por ejemplo, cello en *pizzicato* frente a arco.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
