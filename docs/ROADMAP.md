# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

El 22c está completado. El siguiente, el 22d, es encontrar el tirón al pintar los primeros trazos en la tablet. Lo medido está en «Medido en la Redmi Pad 2 Pro», más abajo.

## Siguiente vuelta (v0.2)

La v0.1 está publicada y probada en la Redmi (29-12-2026). Para el próximo APK:

- **Avisos de licencia dentro de la app:** los de `THIRD_PARTY_NOTICES.md` y los del motor y sus librerías (`Engine.get_license_text()` y `Engine.get_copyright_info()`). El APK de la v0.1 no lleva ninguno. Falta decidir dónde se ven.
- **Tirón al pintar los primeros trazos en Android:** es el 22d. Falta saber si es el shader o el sonido.
- **Pantalla negra al arrancar en Android:** 1,3 s entre la medusa que pone el sistema y la de Godot. Medido una vez, en un arranque en frío; sin investigar. El sistema pone además un fondo gris oscuro y Godot, azul noche.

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

### Medido en la Redmi Pad 2 Pro (Slice 22a, 29-12-2026, APK de depuración)

Carga artificial de `diagnostics.gd`: 128 trazos muy apilados, 32 con los tres matices, 12 capas, a 2560 x 1600.

| | fotograma | GPU | audio | peor bloque |
|---|---|---|---|---|
| Papel, nitidez 1,5 | 167 ms | 165 ms | 71 % | 130 % |
| Noche, nitidez 1,5 | 223 ms | 224 ms | 71 % | 104 % |
| Noche, nitidez 2,2 (con el panel de Gemini encima) | 298 ms | 294 ms | 17 % | 97 % |

- **Audio:** ningún corte según AAudio y 51 ms de latencia de salida. El salto de 71 a 17 % con la misma carga apunta a la frecuencia o al núcleo que da Android, no al motor. Sin demostrar.
- **De noche se pinta también el papel, tapado por la hoja nocturna.** En el PC, la ventana gasta 0,08 ms de GPU vacía y 5,2 con los trazos, más 1,5 de la hoja de noche: tres cuartas partes sobran. Las dos nitideces de la tablet dan la misma proporción.
- **En papel,** los trazos se pintan siempre a la resolución de la pantalla. Quitar su tinta baja en el PC de 4,5 a 3,5 ms; el resto deben de ser los matices, sin aislar.

### Slice 22b, completado y medido en la Redmi (29-12-2026)

1. De noche ya no se pinta la versión de papel que tapa la hoja nocturna. Lo que añaden los trazos a cada fotograma en el PC (1152 x 648; con menos de 20 trazos, el ruido no deja medirlo):

| | antes | ahora |
|---|---|---|
| 128 trazos | 5,6 ms | 2,9 ms |
| 128 trazos largos y a fondo | 12,8 ms | 4,5 ms |

   Estimado en la tablet para la carga del 22a: de 224 a unos 60 ms a nitidez 1,5 y menos de 30 a nitidez 1.
2. El búfer de AAudio se ajusta solo.
3. Medido en la Redmi:

| | fps | GPU |
|---|---|---|
| Papel, sin trazos | sin anotar | 11,9 ms (13,5 el peor) |
| Papel, 5 trazos | 29-37 | 21 ms |
| Papel, 20 trazos | 29-34 | 23,6 ms |
| Noche, 5 trazos | 60 | 8,7 ms |
| Noche, 20 trazos | 60 | 11 ms |
| 128 trazos (falta saber si en papel, de noche o en los dos) | 6 | 161 ms |

   - **De noche, un dibujo normal va a 60 fps.**
   - **En papel no llega:** según el registro, de 0 a 9 trazos cae de 60 a 30 fps y pasa de 5-12 a 20-26 ms de GPU. Pesan la hoja y lo pintado, pero no es proporcional: 5 trazos (uno, con los tres matices) añaden unos 9 ms y los 15 siguientes, 2,6.
   - **La GPU cambia de velocidad sola:** la misma hoja vacía dio de 5 a 12 ms. Dos medidas sueltas no se pueden comparar.
   - **Dedo:** la pantalla manda siempre 0,001 de presión, se apriete lo que se apriete. El tamaño de la huella (`ABS_MT_TOUCH_MAJOR`) tampoco sirve: en 30 toques solo da de 3 a 6 y no cambia durante el trazo. Con el dedo, apretar no se puede detectar en esta tablet. El lápiz sí tiene presión propia (de 0 a 4.095), sin probar. Con la velocidad, los trazos de la prueba usan de 0,12 a 0,95.
   - **Audio:** el búfer baja de 1.536 a 576 muestras en unos 6 s y la latencia, de 52 a 32-36 ms, sin un solo corte. Con un bloque caro sube a 768 y luego vuelve. Hay vía rápida, pero no MMAP: el modo exclusivo no ayudaría, y lo que queda ya no es búfer nuestro (12 ms).
4. Para leer las medidas desde el PC, la tablet necesita la depuración USB encendida; sin ella solo se ve como almacenamiento.

5. **Dedo, decidido:** su presión sale de la velocidad (`finger_by_speed`), puesta de serie. En las gotas sueltas la fuerza se decide en los primeros 20 ms, así que con el dedo suenan todas casi igual de fuertes.

### Slice 22c, completado y medido en la Redmi (29-12-2026)

Papel más ligero sin cambiar el dibujo ni la regla «nunca bitmaps». Todo, a 2560 x 1600.

**En uso real:** Colinas, con la barra y uno de cada cinco trazos con los tres matices. Una pasada de cada versión, de unos 3 minutos.

| trazos | al empezar | shaders recortados | y 60 fps fijos | y Eco aligerado |
|---|---|---|---|---|
| 0 | 60 | 60, y luego 31 | 60 | 60 |
| 5 | 28-40 | 60 | 60 | 60 |
| 10 | 30-49 | 50-56 | 60 | 58-60 |
| 15 | 50 | 29-43 | 56-60 | 60 |
| 20 | 30 | 50 | 54-55 | 57-58 (60 sin el medidor) |

**Por partes:** ms de GPU a tope, con «Perfil».

| | al empezar | ahora |
|---|---|---|
| Papel vacío | 4,2 | 2,8 |
| Colinas vacío | 5,4 | 3,7 |
| Barra de la app | 1,5 | 1,4 |
| 20 trazos sin matices, lo que añaden | 7,6 | 3,1 |
| 20 con Agua, lo que añade | 4,8 | 5,7 |
| 20 con Brisa, lo que añade | 5,2 | 5,5 |
| 20 con Eco, lo que añade | 17,2 | 10,7 |
| 20 con los tres, lo que añaden | 26,1 | 17,8 |
| 20, con los tres matices en 4 y la hoja | 18,3 | 11,4 |
| 128 sin matices | 46 | 25 |
| 128, con matices en 1 de cada 4 | 148 | 87 |
| 128 de noche, nitidez 1 / 1,5 | 27 / 57 | 27 / 57 |

- **Lo caro de la tinta era el shader, no los píxeles:** `dry.gdshader` llevaba siete materiales juntos. Una GPU móvil paga también lo que no usa.
- **El Eco es la cinta entera pintada tres veces:** lo que se ahorra en un material se ahorra cuatro.
- **Atasco a 30 fps:** tras un rato por debajo de 60, la pantalla bajaba a 50 o 30 Hz y ya no volvía, ni con el lienzo vacío. Con 60 fps fijos y `swappy_mode` a 0 no ha vuelto a pasar. Se probaron juntos: no se sabe cuál lo arregla.
- **La «Nitidez» no cambia nada en papel.** La ventana entera a 1,5 bajaría de 11,4 a 6,6 ms, y a 1, a 3,8.
- **Guardar los trazos ya pintados** costaría 2,4 ms fijos por leer la imagen: solo compensa en lienzos cargados.
- **Cómo se mide:** Android no deja quitar la sincronía ni leer la velocidad de la GPU. Por eso el perfil la mantiene a tope con un patrón fijo y vale la columna de la GPU, no la del fotograma. En uso real, al revés: valen los fps, no los ms.
- **Probado y descartado:** `discard` en lo vacío (0,1 ms) y saltarse las gotas lejanas (0,6 ms de Eco), que cambia la forma de las ya pintadas.

**Queda abierto:**
- **Tirón al pintar los primeros trazos**, de medio segundo si son cinco de golpe y de 0,15 a 0,2 en los siguientes. Es lo primero que hay que mirar: falta saber si es compilar el shader o preparar el sonido.
- Con 20 trazos se pierde algún fotograma suelto. El Agua y la Brisa van en una rejilla que llega a 64 px alrededor del trazo, mucho más de lo que pintan: se podría recortar.
- La pantalla se queda a 120 Hz: falta medir el calor y la batería en una sesión larga.

**Después, sin decidir:**
- Para lienzos muy cargados: pintar los trazos a menos resolución que la pantalla, o guardar ya dibujados los que están secos. Lo segundo roza la regla «nunca bitmaps».
- Ver por qué el audio pasa de 17 a 71 %.

- **Vídeo:** `AVAssetWriter` en iOS, y `AMediaCodec` con `AMediaMuxer` (NDK) en Android, detrás de `VideoWriter`. Está decidido.
- **Espejo:** empujar 32 trazos largos a `8x` cuesta hasta 3,6 ms de CPU por fotograma en el PC.
- **Audio:** 12 capas gastan un 7,8 % de un núcleo del PC sin matices. Falta medirlo en una tablet real.
- **Guardar vídeo:** mientras tanto hay tres obras vivas a la vez, la del lienzo, la de la tira y la del vídeo. En una tablet puede convenir parar la de la tira.
- **Abrir una obra larga:** sus trazos tardarían de 4 a 6 s en aparecer del todo (estimado, sin medir en ninguna tablet). Lo más caro son los matices, que siguen en GDScript.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
