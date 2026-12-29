# Roadmap de Chroma Orchestra

Decisiones de diseño e ideas para los próximos slices. Nada de lo que hay aquí está implementado, salvo donde se diga: lo ya hecho está en [`CLAUDE.md`](../CLAUDE.md), y el detalle de cómo se decidió, en [`HISTORY.md`](HISTORY.md). El orden es orientativo.

## Principios fijos del proyecto

- **Cero sensación de DAW:** sin cifrados de acordes, BPM ni parámetros técnicos visibles. Todo se comunica mediante color, textura, gesto y personajes.
- **Pies en la tierra:** priorizar siempre lo que se siente bien dibujando libremente con la Wacom. Descartar las ideas teóricas que estorben el gesto.
- **Motor liviano en tiempo real:** los `.mid` nunca se leen en vivo. Todo el análisis y el emparejado ocurren offline, en Python, hacia `.chroma-scene` ligeros, con precálculo en el hilo de control y cero asignaciones en `dsp_core`.

## Próximos slices

El siguiente es el 22b; está en «Medido en la Redmi Pad 2 Pro», más abajo.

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
- **Dedo:** apretar no cambia ni el grosor ni la intensidad. Seguramente HyperOS manda una presión fija; falta leerla en la línea «dedo» del medidor. Si es fija y menor que 1, `stylus_input.gd` toma el dedo por un lápiz y no simula la presión con la velocidad.
- **Falta medir, al arrancar el 22b:** de 4 a 5 trazos a nitidez 1, la presión que manda el dedo, y si se oyen chasquidos o se nota retraso al tocar.

**Slice 22b, el siguiente:**
1. No pintar de noche la versión de papel (tinta y matices) que tapa la hoja nocturna, salvo durante la transición entre fondos. La imagen no debe cambiar. Estimado para esta carga: de 224 a unos 60 ms a nitidez 1,5 y menos de 30 a nitidez 1.
2. Repetir la prueba en la Redmi, con lo que falta por medir.

**Después, sin decidir:**
- Aligerar el papel: pintar los trazos a menos resolución que la pantalla, o guardar ya dibujados los que están secos. Lo segundo roza la regla «nunca bitmaps».
- Un trazo con vida sin presión: que la dé la velocidad del dedo. Toca `stylus_input.gd`, validado con la Wacom.
- Bajar la latencia y ver por qué el audio pasa de 17 a 71 %.

- **Vídeo:** `AVAssetWriter` en iOS, y `AMediaCodec` con `AMediaMuxer` (NDK) en Android, detrás de `VideoWriter`. Está decidido.
- **Espejo:** empujar 32 trazos largos a `8x` cuesta hasta 3,6 ms de CPU por fotograma en el PC.
- **Audio:** 12 capas gastan un 7,8 % de un núcleo del PC sin matices. Falta medirlo en una tablet real.
- **Guardar vídeo:** mientras tanto hay tres obras vivas a la vez, la del lienzo, la de la tira y la del vídeo. En una tablet puede convenir parar la de la tira.
- **Abrir una obra larga:** sus trazos tardarían de 4 a 6 s en aparecer del todo (estimado, sin medir en ninguna tablet). Lo más caro son los matices, que siguen en GDScript.

## Aparcado a propósito (fase posterior)

- **Puzles sensoriales opcionales:** detrás de los slices 11 a 14, y solo cuando el modo *free draw* esté redondo por sí solo. Sería una capa opcional de gamificación ligera, sin presión ni puntuaciones. La referencia es *Botanicula*: elementos dormidos en el bioma que despiertan con determinados instrumentos, gestos o equilibrio sonoro.
