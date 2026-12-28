# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### `FORMAT` 4, compartido por el 19d y el 20b

- Sirve para los dos: `muted` en el trazo y su toma en la cinta (19d), y `drops` y el toque suelto (20b). Los dos están ya escritos. Son campos distintos y opcionales; una obra puede llevar uno, otro o los dos, y cada uno se lee por su cuenta. Si falta, vale lo de siempre: encendido y sin gotas.
- **Se escribe el menor que haga falta:** 4 si hay algo apagado (también si solo queda en la cinta) o gotas sueltas; 3 si solo hay arcos; 2 si no hay nada de eso. Los arcos tienen su propia constante, `WorkFile.BOWED`.
- **Condición:** que no se publique ninguna versión entre los dos cortes. Si se publicase con solo el 19d, no sabría leer las gotas, y el 20b tendría que ser el 5.

### Slice 20 — Dibujar la melodía

**Diseño aprobado (2026-12-28).** El 20a está escrito, pendiente de aprobar de oído y con la Wacom; el 20b está completado y probado con la Wacom; el 20c tiene el diseño cerrado y está sin empezar. Cada toque del lápiz es una nota y, al arrastrar, suena cada cuerda que cruza el trazo. Es otro toque del pincel, en el lienzo de siempre, y aprovecha lo que ya hay de los trazos de arco: gesto grabado, vuelta en su beat, goma, cinta y archivo.

**Decidido:**
- **Instrumentos:** arpa y celesta, con Gotas/Puntos; con un pigmento claro, la celesta, como hasta ahora. Sus voces ya existen y no se tocan. El clarinete necesita antes un timbre soplado: queda fuera.
- **Notas:** la altura (Y) elige la nota y el color, entre cuáles, con la regla de los arcos (`bow_note()`): tierras, fundamental y quinta; cuerpo, la tríada; luces, también la 7.ª y la 9.ª. Se guarda la altura, nunca la nota. El gesto vuelve cada 4 compases (véase el 20b), así que la melodía **no se repite idéntica**: conserva el ritmo y el dibujo, y sus notas se adaptan al acorde vigente en cada vuelta, dentro de una sección y al cruzar de A a B. También cambia con la escena.
- **Ritmo:** en directo, el de la mano. Al volver, el trazo entero se acerca a la semicorchea más próxima y se corrigen tres cuartas partes del desvío. Dentro del trazo no se ajusta nada: un *glissando* conserva su forma.
- **Un solo lienzo:** convive con bucles y arcos. Los dos modos siguen en «Futuro, a discutir».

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
- **Dibujo:** una gota por nota tocada, más gorda cuanto más fuerte. El hilo entre ellas, que puso el 20b, se quita en el 20c. Un toque es una sola gota. La punta cambia el tamaño, no el sonido. Las gotas se fijan al pintar: cambiar de escena no las mueve.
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
- **Versiones:** `FORMAT` 4 en las obras con gotas sueltas, el mismo del 19d (véase «`FORMAT` 4»); con solo arcos sigue siendo 3 y, sin nada de eso, 2. `DRAWING_VERSION` y `kSoundVersion` no suben, y «La gran ola» no se rehace. `Touch` está en los archivos: el valor nuevo va al final.
- **Sin gotas sueltas:** idéntico bit a bit.

**Cortes,** cada uno en su commit, con sus tests y su prueba con la Wacom:

#### Slice 20a — Pulsar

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

**Diseño cerrado (2026-12-28), aprobado en movimiento sobre `out/boceto_slice20c.html`; sin empezar en Godot.** Cada nota, al tocarla y en cada vuelta, eriza su gota como un ferrofluido: púas que oscilan y se recogen. También con otra escena, hacia atrás en la tira y en el vídeo.

**El boceto** no está en git. De él se portan las fórmulas (`contour`, `swing`, `prong`, `liquid` y lo que pintan `day` y `night`); al cerrar el 20c se borra. Aún dibuja el hilo entre gotas, que se quitó después: no portarlo. Su ruido y su Bloom son imitados, así que el tono se ajusta en Godot.

**En reposo:**
- **Sin hilo entre las gotas:** ni en reposo ni en movimiento. Un barrido sigue siendo un solo trazo, con un solo Deshacer, y su recorrido se conserva porque de él salen los pulsos.
- **Gota:** en un barrido se estira un 13 % hacia donde iba el lápiz; un toque queda casi redondo (3 %). En papel, centro claro y saturado, pigmento hacia un lado y borde fino e irregular. De noche, núcleo vivo, velo, contorno encendido por un lado y halo corto (1,6 radios más 9 px).
- **Salpicaduras:** solo en notas fuertes, hacia un mismo lado: hasta 4 en papel y 3 de noche.

**El pulso.** `R`, el radio; `f`, la fuerza, de 0 a 1; `n`, las púas; `t`, segundos desde la nota. Donde hay dos valores, arpa y celesta:
- **Púas:** de 3 a 5 anchas en el arpa y de 7 a 10 finas en la celesta, más cuanto más aguda. `n` sale de la nota que da `list_plucks`, así que puede cambiar en cada vuelta. Falta fijar qué nota da cuántas.
- **Caída:** `tau = (0,46 o 0,27) · mix(0,85, 1,15, f)`. Dura `3,6 · tau`: de 1,4 a 1,9 s y alrededor de 1 s.
- **Vaivén:** `s = (1 - e^(-t/0,028)) · e^(-t/tau) · (q + (1 - q) · cos(2π · hz · max(t - 0,05, 0)))`, con `q = mix(0,50, 0,16, f)` y `hz` de 2,3 a 3,1 o de 4,6 a 6,2, según `n`, por `mix(0,9, 1,1, f)`.
- **Contorno:** el de la gota más `largo · |s| · (0,5 + 0,5 · cos(n·a + fase))^p`, con `p` 1,5 o 3,4. La fase es π cuando `s` es negativo: en el rebote salen por los huecos.
- **Largo:** en papel, `R · mix(0,55, 0,85, f) + 3` px; de noche, `R · mix(0,60, 1,05, f) + 4`. En la celesta, por 0,92.
- **Noche:** crestas brillantes en las puntas y núcleo encendido, con el resplandor pegado al contorno, sin halo que se abra.
- **Papel:** una sola masa de tinta, más oscura en el borde y las puntas, con un brillo húmedo. Al recogerse, un anillo capilar fino, desde `1,05 · tau` y durante `1,15 · tau`. Al acabar, el papel queda idéntico.
- **Tiempos en segundos,** como el sonido, no en beats como los arcos: a otro tempo vibra igual.
- **Barridos rápidos:** las púas de dos gotas pegadas se cruzan. Está aprobado; no se recortan.
- **Ojo:** en el boceto un mismo número da el radio y la fuerza. En Godot van aparte: la punta cambia el tamaño, no la vibración.

**Cómo se hace:**
- **Mallas:** las gotas en reposo siguen en la suya. Los pulsos van en otra, un cuadro por nota con su beat, su fuerza y su `n`, que viaja con su centro al empujar. Se rehace una vez por vuelta, también para lo que aún suena de la anterior; en cada fotograma solo cambia un número por trazo. Fuera de su pulso, el shader reduce el cuadro a un punto.
- **Solo hacia fuera:** la gota en reposo sigue debajo, así que el pulso nunca la encoge.
- **`list_plucks` en los dos puentes:** hoy calcula siempre las notas de la primera vuelta. Tiene que recibir en qué beat de la escena empieza la que se pide; `dsp_core` ya lo admite y no cambia. `replay_audio.gd` no la tiene y debe contestar lo mismo, para «Volver a ver» y el vídeo.
- **Apagados (`muted`):** sin pulso. Uno que se apaga a mitad se desvanece con el trazo, en unos 0,1 s (`GHOST_TIME`).
- **Al quitar el hilo, revisar:** la goma y el toque de apagar, que hoy también aciertan en él. Una pasada entre dos gotas no debería hacer nada, porque ahí ya no se ve nada; si cambia lo que se lleva la goma, las cintas de antes se repetirían distintas y habría que subir `DRAWING_VERSION`. También los matices, cuya aureola lo sigue.
- **No cambian** el sonido, `FORMAT` ni `kSoundVersion`.

**Objetivo de coste:** menos de 1 ms más de GPU con 128 trazos volviendo a la vez, medido de día y de noche.
- **Tests:** grupo `vuelta`, con ventana también el dibujo, y `gotas`, que hoy comprueba el hilo; gotas sueltas en la pieza de `video_check.gd`; y en `audio_bridge_check.gd`, las notas de una vuelta que cae en la B.
- **Con la Wacom:** que se reconozca qué gota suena, de día y de noche, y «Volver a ver».

### Después del 20c — El arco de la viola y el del clarinete

**Es el siguiente bloque, decidido (2026-12-28);** sin diseñar ni numerar. Hoy solo frota el cello (`can_bow()`). Se tocarían como él, con el toque «arco» y lo que ya hay de los Slices 19a a 19c: una voz por trazo, la presión sostiene y el gesto vuelve en su compás.
- **Viola:** su propio timbre frotado. El de sus bucles no se toca.
- **Clarinete:** no frota, sopla: necesita un timbre soplado en el que la presión sea el aire.
- Cada timbre se aprueba de oído, en `dsp_core`, antes de llegar al lienzo.
- **Por decidir:** si va en un slice o en dos, qué herramientas los llevan, cómo se llama el toque del clarinete y si las gotas sueltas llegan también a él.

**Fuera del Slice 20, sin fecha:** repetir una nota apretando de nuevo sin levantar el lápiz y mover notas ya pintadas.

## Futuro, a discutir

Nada de esto está decidido. Se habla antes de planificarlo.

- **Dos modos de lienzo:** Modo Libre, de bucles y texturas, como hoy; y Modo Pieza, lineal, con MIDI. El Slice 20 dibuja la melodía en el lienzo de siempre: se vuelve a hablar si, con la Wacom, se echa en falta un modo aparte.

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
