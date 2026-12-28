# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 21 — Toque continuo para la Acuarela/Spray y el Lápiz

**Diseño cerrado (2026-12-28). Completados, el 21a, el 21b y el 21c; el siguiente es el 21d.** El Lápiz es el único pincel sin toque a mano en el lienzo. Los dos se tocan como el Carbón, con lo que ya hay de los Slices 19a a 19d: una voz por trazo, la presión sostiene, y el gesto vuelve cada 1, 2 o 4 compases y se puede borrar, apagar, guardar y volver a ver.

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
2. **21b, viola en el lienzo: completado.** Cómo ha quedado, en `CLAUDE.md`. Por mirar con la Wacom, sin bloquear nada: el velo de noche. La fila «toque» sale también con Acuarela/Spray.
   - **En reposo:** en papel, una aguada con 3 o 4 vetas anchas y suaves; de noche, un velo con pocos hilos anchos. El shader de noche no distinguía una herramienta de otra: tiene un aspecto propio.
   - **La vuelta:** en papel, la aguada se rehumedece: el borde se funde hacia dentro y vuelve al secar, con lo que ya hace una acuarela recién pintada (`fresh`). De noche, una onda de luz a todo lo ancho, más lenta que el hilo del cello.
   - Basta con capturas, sin boceto.
3. **21c, clarinete soplado (`dsp_core` y puente): completado y aprobado de oído (2026-12-28).** Cómo ha quedado, en `CLAUDE.md`.
   - Voz nueva (`blown_voice.h`): la presión es el aire, con golpe de lengua al apretar de golpe y 2 clarinetes a la vez.
   - `test_slice21c_soplo.wav`: notas sueltas, crescendo, frase ligada, *staccato*, *divisi* a 2 y conjunto con cello y viola.
4. **21d, clarinete en el lienzo.** El toque se llama «soplo».
   - **Aspecto, decidido sobre boceto animado (2026-12-28): variante A, «Aliento», en papel; variante B, «Volutas», de noche.**
   - **Boceto:** `out/boceto_slice21d.html`, sin versionar. Tiene las fórmulas exactas que hay que portar: `INK_FS` con `variant` 0 y `LIGHT_FS` con `variant` 1. Se borra al cerrar el 21d.
   - **En reposo:** en papel, una línea nítida de grafito con un difumino leve; de noche, un hilo fino con un vaho tenue. La presión abre el vaho; la línea apenas engorda.
   - **Al sonar, en papel (A):** una nube de grafito pegada a la línea, que se abre a los dos lados y se recoge. Al acabar, el papel queda idéntico.
   - **Al sonar, de noche (B):** el aire se despega de la línea en jirones que se rizan, se van y se deshacen; no vuelven.
   - **También en directo:** el vaho sale bajo el lápiz mientras se dibuja, no solo en la vuelta, y se apaga a su paso al levantarlo. Es nuevo: hoy los arcos solo se recorren en la vuelta.
   - **Puntas redondas:** cada vértice lleva un dato más, cuánto le falta a la cinta para tener todo su ancho (`whole` en el boceto: 0 en la punta, 1 en el cuerpo). Sin él, un *staccato* sale en rombo. Además, una nota corta nunca es más ancha que larga.
   - **Apagado:** el aspecto fantasma del 19d, sin vaho.
   - **GPU:** ni mallas ni pasadas nuevas, y como mucho 0,3 ms más que hoy con 128 trazos, medido con `--only=coste`. En el boceto, con dos sonando, unos 0,1 ms más de noche y menos en papel; es orientativo, porque el pincel con el que se compara está simplificado.
   - **Ojo al portar:** de noche, el boceto usa la presión tal cual, y el shader de Godot recibe la carga (`_loads`). La cinta es mucho más ancha que la línea: la goma y los matices tienen que medir lo que se ve en reposo, no la cinta.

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
