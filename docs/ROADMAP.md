# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

El 22b está completado; el siguiente es el 22c, perfilar el papel. Los dos están en «Medido en la Redmi Pad 2 Pro», más abajo.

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

### Slice 22c, siguiente: perfilar el papel por separado

Primero medir y después elegir qué aligerar. No cambia el dibujo ni la regla «nunca bitmaps».
1. **Medidor:** un botón que quite por separado el fondo, la tinta y los matices, solo en el APK de pruebas.
2. **Medir en la Redmi, a nitidez 1:** la hoja vacía, 5 y 20 trazos sin matices y los mismos con matices, quitando una parte cada vez. En orden A-B-A y varios segundos cada una, porque la GPU cambia de velocidad; si `adb` deja leerla, anotar también su frecuencia.
3. **Aclarar los 161 ms con 128 trazos:** repetirlos en papel y de noche, por separado.
4. **Elegir con los datos.** Sospechosos, sin demostrar: `canvas_day.gdshader`, a la resolución de la pantalla en cada fotograma, y las pasadas de los matices.
- **Meta:** 60 fps en papel con 20 trazos, es decir, menos de 16,7 ms de GPU con margen, y la imagen que se decida conservar comprobada con el grupo `fondos` y `papel`.

**Después, sin decidir:**
- Si el 22c no basta: pintar los trazos a menos resolución que la pantalla, o guardar ya dibujados los que están secos. Lo segundo roza la regla «nunca bitmaps».
- Ver por qué el audio pasa de 17 a 71 %.

- **Vídeo:** `AVAssetWriter` en iOS, y `AMediaCodec` con `AMediaMuxer` (NDK) en Android, detrás de `VideoWriter`. Está decidido.
- **Espejo:** empujar 32 trazos largos a `8x` cuesta hasta 3,6 ms de CPU por fotograma en el PC.
- **Audio:** 12 capas gastan un 7,8 % de un núcleo del PC sin matices. Falta medirlo en una tablet real.
- **Guardar vídeo:** mientras tanto hay tres obras vivas a la vez, la del lienzo, la de la tira y la del vídeo. En una tablet puede convenir parar la de la tira.
- **Abrir una obra larga:** sus trazos tardarían de 4 a 6 s en aparecer del todo (estimado, sin medir en ninguna tablet). Lo más caro son los matices, que siguen en GDScript.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
