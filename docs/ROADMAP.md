# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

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

**Diseño cerrado (2026-12-28).** Tres pasos, cada uno en su commit. El 1, el 2 y la primera mitad del 3 están hechos; su resumen, en `CLAUDE.md`.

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
   - **La vuelta (implementada, pendiente de prueba con la Wacom):** la luz que recorre el trazo y la tinta que se moja a su paso.
   - **Próxima sesión, con la Wacom en la mano:**
     - El tacto de la presión: su curva.
     - El punto ligeramente nasal del registro medio-agudo a solas. Hasta entonces, el timbre no se toca.
     - En papel, si conviene subir un poco el contraste de la tinta húmeda en los trazos finos, vista en movimiento (`wetness()` y `pool`, en `ink.gdshaderinc`).

**Fuera del 19b, sin fecha:** el timbre frotado de la viola y el soplado del clarinete.

## Futuro, a discutir

Nada de esto está decidido. Se habla antes de planificarlo.

- **Dibujar con MIDI:** el eje vertical, filtrado a las notas de la tonalidad o del acorde activo (*Scale/Chord Fold*). Los trazos de arco del Slice 19 ya eligen así la nota. Usaría los eventos del Slice 17.
- **Dos modos de lienzo:** Modo Libre, de bucles y texturas, como hoy; y Modo Pieza, lineal, con MIDI. Se dejó para después del Slice 19.

## Ideas sin slice asignado

- **Otras herramientas:** mover trazos ya pintados.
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
