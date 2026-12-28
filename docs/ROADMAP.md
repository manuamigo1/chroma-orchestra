# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 21 — Toque continuo para la Acuarela/Spray y el Lápiz

**Diseño cerrado (2026-12-28). Hecho, el 21a; el siguiente es el 21b.** En el lienzo, hoy solo el Carbón, con el cello, tiene un toque continuo. Los otros dos pinceles se tocan como él, con lo que ya hay de los Slices 19a a 19d: una voz por trazo, la presión sostiene, y el gesto vuelve cada 1, 2 o 4 compases y se puede borrar, apagar, guardar y volver a ver.

| Pincel | Instrumento | Toque | Registro | Voces a la vez |
|---|---|---|---|---|
| Carbón / Tiza | cello | arco, sin cambios | 36–64 | 6 |
| Acuarela / Spray | viola | arco | 50–84 | 4 |
| Lápiz | clarinete | soplo | 55–89 | 2 |

**Decidido para los dos:**
- **Límites:** 6 + 4 + 2, la mitad de las 24 voces. Lo continuo es lo último que se roba, así que el resto queda para bucles y gotas. `Bow.let_go()` pasa a contar por instrumento, como el motor.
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
2. **21b, viola en el lienzo.** La fila «toque» sale también con Acuarela/Spray. El motor y el puente ya la admiten; en Godot faltan `Brushes.hand_of()`, el límite por instrumento de `Bow.let_go()` y el puente falso de los tests, que solo acepta el cello.
   - **En reposo:** en papel, una aguada con 3 o 4 vetas anchas y suaves; de noche, un velo con pocos hilos anchos. Hoy el shader de noche no distingue una herramienta de otra: hace falta un aspecto propio.
   - **La vuelta:** en papel, la aguada se rehumedece: el borde se funde hacia dentro y vuelve al secar, con lo que ya hace una acuarela recién pintada (`fresh`). De noche, una onda de luz a todo lo ancho, más lenta que el hilo del cello.
   - Basta con capturas, sin boceto.
3. **21c, clarinete soplado (`dsp_core`).** Voz nueva (`blown_voice.h`), con la caña, el tubo y el soplo de `ClarinetVoice` movidos por la presión, que es el aire.
   - **Flojo:** aire y un hilo casi puro. La nota nace de la nada y nunca queda solo ruido.
   - **Fuerte:** se abre la caña y crecen los armónicos. El tono baja apenas, como en uno real, y siempre muy sutil: **unos pocos cents**, para que no roce con el resto de la orquesta. Lo vigila un test.
   - **Ataque:** apretar de golpe da un golpe de lengua; despacio, ninguno. A mitad de nota, un acento de aire.
   - **Cambio de nota:** ligado y rápido, sin glissando y casi sin vibrato.
   - Su `.wav`, con los mismos apartados a 2 voces, se aprueba de oído antes de seguir.
4. **21d, clarinete en el lienzo.** El toque se llama «soplo».
   - **Primero, un boceto HTML,** en papel y de noche, con dos variantes del vaho: es una animación nueva.
   - **En reposo:** en papel, una línea nítida de grafito con un difumino leve; de noche, un hilo fino con un vaho tenue. La presión abre el vaho; la línea apenas engorda.
   - **La vuelta:** en papel, un vaho de grafito se abre a los lados y se recoge; de noche, una bruma sale de la línea y se disipa.

## Futuro, a discutir

Nada de esto está decidido. Se habla antes de planificarlo.

- **Dos modos de lienzo:** Modo Libre, de bucles y texturas, como hoy; y Modo Pieza, lineal, con MIDI. Las gotas sueltas (Slice 20) dibujan la melodía en el lienzo de siempre: se vuelve a hablar si, con la Wacom, se echa en falta un modo aparte.

## Ideas sin slice asignado

- **Otras herramientas:** mover trazos ya pintados, y también notas sueltas dentro de un barrido.
- **Repetir una nota** de arpa o celesta apretando de nuevo, sin levantar el lápiz.
- **Romper simetrías con la goma (prioridad baja):** hoy, borrar en una copia borra lo mismo en todas, también con la simetría apagada. Visto con la Wacom.
  - **Por qué:** las copias son un solo trazo, con unos solos puntos y una sola marca de borrado (`gone`).
  - **Qué haría falta:** una marca por copia, o separar el trazo al borrarlo, y decidir qué pasa con la `phase_mask`, los matices, el empuje reflejado, Deshacer y el archivo.
  - Las cintas ya grabadas se repetirían de otra manera: exige subir `DRAWING_VERSION` o marcar en cada pasada cómo borraba.
- **Borrado parcial en Paisaje:** hoy la goma se lleva la forma entera. Que borre solo por donde pasa, como en los trazos, en el césped y en las formas con textura (mancha, cielo, colina y silueta). Visto con la Wacom.
  - El césped es lo más sencillo: ya guarda el pie y la punta de cada brizna, y bastaría con quitar las que toca.
  - Las demás son una máscara que el shader convierte en aguada: habría que restarle el paso de la goma, y decidir si el corte saca borde húmedo como el resto del contorno.
  - Las cintas ya grabadas se repetirían de otra manera: exige subir `DRAWING_VERSION` o marcar en cada pasada cómo borraba.
- **Articulaciones:** solo si algún instrumento sigue sonando demasiado uniforme, 2 o 3 alternativas. Por ejemplo, cello en *pizzicato* frente a arco.
- **Fuerza de cada trazo (Slice 16b):** que conserve al soltarlo la fuerza con la que se pintó. Cambia el sonido validado: iría en un slice aparte, con A/B de oído.
- **Sonido (Slice 13b):** aprovechar el margen de salida en tablet, porque hoy quedan unos 6 dB por debajo del limitador, sin duplicar modos en la interfaz. Coro y percusión suave, sintetizados.
- **Equilibrio y exportar (Slice 14a):** un nivel por capa sobre el propio trazo, con el mismo gesto, y un archivo por instrumento.
- **Más biomas:** el pack trae otros 12 géneros. Hoy se verían con una flor; cada uno necesitaría su criatura, su paleta y su tempo.

## A revisar antes de publicar

- La licencia del pack de acordes, antes de compartir piezas hechas con sus progresiones.

## A revisar en el hito móvil

- **Vídeo:** `AVAssetWriter` en iOS, y `AMediaCodec` con `AMediaMuxer` (NDK) en Android, detrás de `VideoWriter`. Está decidido.
- **Espejo:** empujar 32 trazos largos a `8x` cuesta hasta 3,6 ms de CPU por fotograma en el PC.
- **Audio:** 12 capas gastan un 7,8 % de un núcleo del PC sin matices. Falta medirlo en una tablet real.
- **Guardar vídeo:** mientras tanto hay tres obras vivas a la vez, la del lienzo, la de la tira y la del vídeo. En una tablet puede convenir parar la de la tira.
- **Abrir una obra larga:** sus trazos tardarían de 4 a 6 s en aparecer del todo (estimado, sin medir en ninguna tablet). Lo más caro son los matices, que siguen en GDScript.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
