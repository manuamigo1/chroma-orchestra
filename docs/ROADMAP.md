# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

### Slice 19c — Bucle de los arcos y orden del paisaje

**Diseño aprobado (2026-12-28).** Va antes del 20b, en dos commits. El bucle está completado, aprobado de oído y probado con la Wacom. Lo siguiente es el orden del paisaje, sin empezar.

**Bucle de 1, 2 o 4 compases, para arcos y gotas sueltas:**
- **Ciclo:** el menor de 4, 8 o 16 beats en el que cabe el gesto; si dura más, 8, 16… compases, entero. Se deduce del beat de su último punto: `FORMAT` no sube.
- **Margen:** en los arcos, 0,25 beats de más no pasan al ciclo siguiente, y esa cola se suelta al volver a empezar. En las gotas no hay margen: se perdería la última nota.
- **Dónde:** en el punto del compás en el que se tocó, a su velocidad y con silencio el resto, en A y en B, con el acorde vigente. La rejilla empieza con cada vuelta de la pieza; si el ciclo no cabe en una, con las que hagan falta. En el Chopin (26 compases) se reajusta en cada vuelta.
- **`lifted`:** calla solo la pasada en la que se tocó. Si el gesto se ha pasado un poco del ciclo, la siguiente ya ha empezado y entra en rampa.
- **La vuelta:** `Bow.since_start()` y `Engine::follow_bows()` hacen la misma cuenta. La tinta tarda 2,6 beats en secarse, así que el shader conoce dos pasadas: la de ahora y la anterior, que sigue secándose. No cambian el contraste, la curva de presión ni el timbre.
- **Lo ya pintado:** los arcos guardados suenan también con la regla nueva. Coinciden más a la vez, y el límite sigue siendo de 6. Sin arcos, idéntico bit a bit; `kSoundVersion` no cambia.

**Orden del paisaje:** fondo → cielo → colinas → mancha, hierba, silueta y Grafito, por orden de creación → trazos.
- La forma se inserta ya en su sitio de `Landscape.shapes`, que usan también la miniatura, «Volver a ver» y el vídeo. Mientras se dibuja se ve también en su sitio; hay que medir lo que cuesta.
- **Obras anteriores:** conservan su orden. Una marca en las tomas nuevas distingue unas de otras al repetir la cinta: la bruma de «La gran ola» va pintada sobre el Fuji y tiene que seguir ahí. `DRAWING_VERSION` no sube.
- **Lo que se pierde:** una colina ya no tapa una silueta, una mancha ni un boceto a Grafito.

**Tests:** `arcos`, `pulso`, `vuelta`, `paisaje` y `ola`, y un render nuevo para aprobar de oído.

### Slice 19d — Apagar y encender trazos

**Diseño aprobado (2026-12-28), sin empezar.** Detrás del 19c y antes del 20b.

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
- **Tests:** `dsp_test`, `audio_device_test`, `audio_bridge_check.gd`, `obras`, `rehacer`, `cinta` y un grupo nuevo, `apagar`.

### `FORMAT` 4, compartido por el 19d y el 20b

- Sirve para los dos: `muted` en el trazo y su toma en la cinta (19d), y `drops` y el toque suelto (20b). Son campos distintos y opcionales; una obra puede llevar uno, otro o los dos, y cada uno se lee por su cuenta. Si falta, vale lo de siempre: encendido y sin gotas.
- **Se escribe el menor que haga falta:** 4 si hay algo apagado (también si solo queda en la cinta) o gotas sueltas; 3 si solo hay arcos; 2 si no hay nada de eso. Hoy los arcos escriben `WorkFile.FORMAT`: al subirlo a 4 necesitan su propia constante.
- **Condición:** que no se publique ninguna versión entre los dos cortes. Si se publicase con solo el 19d, no sabría leer las gotas, y el 20b tendría que ser el 5.

### Slice 20 — Dibujar la melodía

**Diseño aprobado (2026-12-28).** El 20a está escrito, pendiente de aprobar de oído y con la Wacom; el 20b y el 20c, sin empezar. Cada toque del lápiz es una nota y, al arrastrar, suena cada cuerda que cruza el trazo. Es otro toque del pincel, en el lienzo de siempre, y aprovecha lo que ya hay de los trazos de arco: gesto grabado, vuelta en su beat, goma, cinta y archivo.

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
- **Dibujo:** una gota por nota tocada, más gorda cuanto más fuerte, y entre ellas un hilo fino por donde pasó el lápiz. Un toque es una sola gota. La punta cambia el tamaño, no el sonido. Las gotas se fijan al pintar: cambiar de escena no las mueve.
- **La vuelta:** cada nota enciende el punto del trazo donde suena. De noche, un destello; en papel, la gota se moja y se seca. Si el acorde o la escena son otros y la nota cae entre dos gotas, se enciende ahí el hilo. Se deduce solo del sitio de la pieza, como en los arcos, así que vale hacia atrás y en el vídeo.

**Qué guarda el gesto:**
- **Lo mismo que un arco:** `{section, beat, points}`, medido una vez a 30 Hz, más `drops`: el sitio y la fuerza de cada gota pintada. `beat` ya va ajustado al pulso, y el primer punto lleva la fuerza con la que sonó el toque.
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

La fila «toque», las gotas, la capa, la grabación, la goma, Deshacer y Rehacer, la simetría, la cinta, el archivo y la exportación.
- **Ciclo base de 4 compases, decidido (2026-12-28):** con la regla del 19c, cada toque suelto es un bucle de 1 compás, y una melodía de varios compases hecha a toques se amontona en uno. En las gotas sueltas, el ciclo pasa a ser de 16 beats como poco; un gesto más largo sigue subiendo a 8, 16… compases. Los arcos no cambian: 1, 2 o 4.
  - Se cambia a la vez en `BowCycle` (`bow.h`) y en `Bow.cycle()` (`bow.gd`), los dos con `plucked`, y en los tests `arcos`, `pulso`, `vuelta` y `audio_bridge_check.gd`. `test_slice19c_bucle.wav` cambia con ello.
- **Tests:** grupo `gotas` del lienzo, con ventana también el dibujo; que un arrastre cuente como un trazo y un Deshacer; gotas sueltas en la pieza de `cinta`, `obras` y `rehacer`; una obra sin ellas se escribe igual que antes. `audio_bridge_check.gd`, con una obra guardada y exportada.
- **Con la Wacom:** pintar una melodía sobre los bucles, borrarla a trozos, guardarla y abrirla. Aquí se ve si los 128 trazos se quedan cortos.

#### Slice 20c — La vuelta

El destello de cada nota al volver, también con otra escena, hacia atrás en la tira y en el vídeo.
- **Tests:** grupo `vuelta`, con ventana también el dibujo, y gotas sueltas en la pieza de `video_check.gd`. Coste de 128 trazos volviendo a la vez.
- **Con la Wacom:** que se reconozca qué gota suena, de día y de noche, y «Volver a ver».

**Fuera del Slice 20, sin fecha:** el clarinete soplado, repetir una nota apretando de nuevo sin levantar el lápiz y mover notas ya pintadas.

## Futuro, a discutir

Nada de esto está decidido. Se habla antes de planificarlo.

- **Dos modos de lienzo:** Modo Libre, de bucles y texturas, como hoy; y Modo Pieza, lineal, con MIDI. El Slice 20 dibuja la melodía en el lienzo de siempre: se vuelve a hablar si, con la Wacom, se echa en falta un modo aparte.

## Ideas sin slice asignado

- **Más instrumentos de arco:** el timbre frotado de la viola y el soplado del clarinete. Hoy solo frota el cello (`can_bow()`).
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
