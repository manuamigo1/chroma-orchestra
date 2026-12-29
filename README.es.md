[English](README.md) · Español

# Chroma Orchestra

Pintar es tocar. Una app en la que cada trazo es una voz de una pequeña orquesta: suena en directo mientras se dibuja, sigue la armonía común y, si se empuja el lienzo, se deforman a la vez el dibujo y el sonido.

Está hecha con Godot 4.8 y un motor de audio propio en C++20 que sintetiza todos los instrumentos en tiempo real, sin reproducir muestras grabadas. Funciona en Windows, con tableta gráfica o ratón, y como prototipo en una tablet Android.

https://github.com/user-attachments/assets/1b85ef91-17b5-46b5-be8c-fd7a244c0821

> 🔊 GitHub reproduce el vídeo silenciado. Conviene activar el sonido: todos los instrumentos se sintetizan en tiempo real.

**[Página del proyecto](https://manuamigo1.github.io/chroma-orchestra/)** · **[Descargar prototipo Android (APK)](https://github.com/manuamigo1/chroma-orchestra/releases/latest)** · **[Arquitectura](#arquitectura)** · **[Compilar desde el código](#compilar-y-ejecutar)** · **[Tests](#tests)** · **[Medidas y límites](#medidas-y-límites)**

## Qué hace

- **Toca lo que se dibuja.** Hasta 128 trazos vectoriales, repartidos en 12 capas y 24 voces. La forma, la altura y el color de cada uno deciden sus notas.
- **Todo suena en el mismo acorde.** Una progresión común manda sobre todos los trazos. Al cambiar de escena cambia la armonía, y lo pintado se adapta.
- **Se puede empujar.** Lo que está cerca del lápiz se deforma, y su filtro, reverb, trémolo y afinación cambian con él.
- **Matices pintados.** Agua, Eco y Brisa se pasan por encima de un trazo para mojarlo, repetirlo o hacerlo temblar, en imagen y en sonido.
- **Papel o noche.** El mismo dibujo es tinta sobre papel o luz sobre fondo oscuro, y se puede cambiar en cualquier momento.
- **Reproducción y exportación.** La pieza se vuelve a pintar sola, con su música, y se exporta a `.wav` de 24 bits o a vídeo `.mp4` (este, solo en Windows).

Trae ocho ambientes con tres armonías propias cada uno ([`tools/write_harmonies.py`](tools/write_harmonies.py)) y una obra de ejemplo: *La gran ola*, con el preludio op. 28 n.º 4 de Chopin.

| Papel | Noche |
|:---:|:---:|
| ![Un dibujo en papel](docs/media/papel.png) | ![El mismo dibujo de noche](docs/media/noche.png) |

## Instrumentos, trazo y sonido

Cada herramienta tiene dos toques. En **bucle**, el trazo pone en marcha una parte escrita sobre los acordes, que varía al repetirse. **A mano**, el lápiz toca el instrumento: la altura elige la nota, siempre dentro del acorde, y el gesto vuelve después en su sitio del compás.

| Instrumento | Herramienta (papel / noche) | Tocado a mano | Cómo se sintetiza | Qué se ve |
|---|---|---|---|---|
| **Cello** | Carbón / Tiza | Arco: la presión es la fuerza y abre el timbre. Hasta 6 a la vez | Sustractiva: tres sierras desafinadas por un paso bajo que mueve el arco, ruido de resina y caja por convolución | Cerdas que siguen el recorrido del lápiz |
| **Arpa y celesta** | Gotas / Puntos; la celesta, con un color claro | Cada toque es una nota y, al arrastrar, suenan las que se cruzan | Arpa: Karplus-Strong. Celesta: seis modos amortiguados y el golpe del macillo | Gotas que se erizan como un ferrofluido con cada nota |
| **Viola** | Acuarela / Spray | Arco, con un timbre más cálido. Hasta 4 a la vez | El mismo método que el cello, con su propia caja | Una banda de seda que ondula |
| **Clarinete** | Lápiz | Soplo: la presión es el aire. Hasta 2 a la vez | Sustractiva: armónicos impares y pares según el registro, filtrados como lo harían la caña y los agujeros, más el soplo | Una línea fina que echa vaho mientras suena |

**Un solo gesto, dos efectos.** Al empujar, el shader deforma los trazos en la GPU y la CPU calcula con la misma fórmula, `1 - smoothstep(0, radio, distancia)`, cuánto afecta a cada capa de sonido. La distancia que se arrastra mueve el filtro y la reverb; la velocidad, el trémolo y la afinación.

## Controles

| Acción | Lápiz o ratón | Teclado | Pantalla táctil |
|---|---|---|---|
| Pintar | Arrastrar | | Arrastrar |
| Fuerza | Lápiz: la presión. Ratón: la velocidad; más lento, más fuerte | | La velocidad: más lento, más fuerte, con más recorrido que el ratón |
| Empujar | Botón derecho o lateral mantenido | Espacio mantenido | Botón «Deformar» |
| Apagar o encender un trazo | Clic derecho o lateral, corto | | Con «Deformar», un toque corto |
| Borrar | Botón de la goma o lápiz invertido | | Botón de la goma |
| Simetría: 2, 4, 6 u 8 copias | Botón de la barra | M | Botón de la barra |
| Deshacer / rehacer | Botones de la barra | Ctrl+Z / Ctrl+Y | Botones de la barra |
| Medidor de rendimiento | Mantener pulsado el contador de trazos | F3 | Mantener pulsado el contador de trazos |

El toque del instrumento, el color y el grosor están en la caja que se abre con la gota de la barra. En el PC se ha probado con una Wacom Intuos; en la tablet, solo con el dedo.

## Arquitectura

```mermaid
flowchart LR
    subgraph app["Godot 4.8 + shaders"]
        input["Entrada<br/>lápiz, ratón y dedo"]
        canvas["Lienzo<br/>trazos vectoriales"]
        gpu["Shaders<br/>deformación, tinta y luz"]
        input --> canvas --> gpu
    end

    subgraph bridge["GDExtension"]
        audio_bridge["AudioBridge"]
    end

    subgraph native["C++20"]
        device["audio_device<br/>miniaudio"]
        dsp["dsp_core<br/>armonía, voces, sala y mezcla"]
        video["video_writer<br/>Media Foundation"]
        device -- "process(buffer, frames)" --> dsp
    end

    canvas <--> audio_bridge
    audio_bridge -- "eventos: cola SPSC<br/>modulación: atómicos" --> device
    device -. "reloj, sección y niveles:<br/>atómicos" .-> audio_bridge
    audio_bridge -- "fotogramas" --> video
    video -- "pide el sonido" --> dsp
```

- **`dsp_core` no conoce Godot ni el dispositivo de audio.** Se compila y se prueba solo. El directo y la exportación usan el mismo código.
- **El hilo de audio no reserva memoria ni usa cerrojos.** Todo se reserva antes de empezar. Los eventos llegan por una cola sin bloqueos y los valores continuos, por atómicos que se suavizan muestra a muestra.
- **El reloj cuenta muestras.** Los eventos caen en su muestra exacta y el resultado no depende del tamaño del bloque.
- **Los trazos no se convierten en imágenes.** Son mallas que se redibujan en cada fotograma, y por eso se pueden deformar, borrar por partes y volver a pintar.

| Carpeta | Contenido |
|---|---|
| [`dsp_core/`](dsp_core) | Motor musical y síntesis, con sus tests |
| [`audio_device/`](audio_device) | Salida en vivo, cola entre hilos y exportación a `.wav` |
| [`video_writer/`](video_writer) | Exportación a `.mp4` |
| [`gdextension/`](gdextension) | Puente entre Godot y C++ |
| [`godot/`](godot) | App, shaders, interfaz y comprobaciones |
| [`tools/`](tools) | Importadores, armonías, ilustraciones y APK |

El registro de medidas y lo pendiente están en [`docs/ROADMAP.md`](docs/ROADMAP.md). [`CLAUDE.md`](CLAUDE.md) reúne las notas internas y las convenciones del repositorio.

## Medidas y límites

Medidas tomadas en diciembre de 2026 con el medidor de la app. En las dos máquinas, los trazos son los de su carga de prueba, con Agua, Eco y Brisa en una parte de ellos.

| | PC (Ryzen 7 5800X, RX 6700 XT) | Redmi Pad 2 Pro (Adreno 810) |
|---|---|---|
| Resolución | 1920 x 1200 | 2560 x 1600 |
| Papel, 20 trazos | 165 fps¹ · GPU 2,0 ms | 57-58 fps² · GPU 15,0 ms |
| Noche, 20 trazos | 165 fps¹ · GPU 1,9 ms | 60 fps¹ · GPU 11 ms |
| Papel, 128 trazos | 108-119 fps · GPU 5,6-6,3 ms | No va fluido · GPU 87 ms³ |
| Noche, 128 trazos | 155-165 fps · GPU 3,8 ms | No va fluido · GPU 27 ms³ |
| Salida de audio | Búfer de 3 x 480 muestras a 48 kHz (30 ms); latencia real sin medir | 32-38 ms de latencia, según Android |
| Cortes de audio | Sin medir | 0 en las pruebas |

¹ Límite de la pantalla en el PC y de la app en Android. ² 60 fps con el medidor oculto. ³ Medido con la GPU a plena carga; los fps con esta carga no están medidos.

- **La versión de escritorio es la completa.** La de Android es una prueba: va fluida con un dibujo normal, pero no con el lienzo lleno, y no exporta vídeo.
- **En la tablet hay un tirón** de hasta medio segundo al pintar los primeros trazos, sin resolver.
- **Falta en móvil:** llamadas, segundo plano y cambios de salida de audio. iOS está previsto, sin empezar.
- **La interfaz está solo en español.**

## Compilar, ejecutar y tests

### Compilar y ejecutar

**Requisitos en Windows:** Visual Studio 2022 con la carga de trabajo «Desarrollo para el escritorio con C++», CMake 3.25 o posterior, Git y Godot 4.8 estándar. Con otro compilador, CMake se detiene.

```powershell
git clone --recurse-submodules https://github.com/manuamigo1/chroma-orchestra.git
cd chroma-orchestra
cmake --preset msvc2022
cmake --build --preset release
```

Eso deja la biblioteca en `godot/bin/`. La primera vez hay que abrir el editor un momento para que registre la extensión; después se puede ejecutar la app. Cambia la ruta por la de tu Godot:

```powershell
$godot = "C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe"
& $godot --headless --path godot --editor --quit-after 300
& $godot --path godot
```

<details>
<summary><b>Android (APK)</b></summary>

Hacen falta el NDK 29.0.14206865, Ninja, Python con `mido` y las plantillas de exportación de Godot 4.8, con el SDK de Android configurado en su editor. Las rutas del NDK y de Godot están escritas en [`CMakePresets.json`](CMakePresets.json) y en [`tools/export_apk.py`](tools/export_apk.py).

```powershell
cmake --preset android-arm64
cmake --build --preset android
python tools/export_apk.py --without-scenes
```

El resultado es `out/chroma_orchestra.apk`. Sin `--without-scenes` sale `out/chroma_pruebas.apk`, que incluye las progresiones importadas y no se debe compartir.

</details>

<details>
<summary><b>Importar progresiones de un pack MIDI</b></summary>

La app también puede usar las progresiones de un pack comercial, que no está en el repositorio porque no se puede redistribuir. Quien lo tenga las importa con [`tools/import_progressions.py`](tools/import_progressions.py), que necesita Python con `mido`. Se guardan fuera del repositorio, en `Documentos/Chroma Orchestra/scenes`, y sustituyen a las propias.

</details>

### Tests

```powershell
# Motor, dispositivo de audio y vídeo
ctest --preset release

# Puente con el dispositivo de audio real, en silencio
& $godot --headless --path godot --script res://tests/audio_bridge_check.gd

# Gestos en el lienzo; se puede limitar a unos grupos
& $godot --headless --path godot --script res://tests/main_canvas_check.gd -- --only=trazos,arco,gotas
```

`ctest` pasa 70 de 70: 68 del motor, uno del dispositivo de audio y otro del vídeo. Cubren, entre otras cosas, la afinación, los clics, la saturación, que no se reserve memoria en el hilo de audio y que el resultado no cambie con el tamaño del bloque. Deja en `out/` varios `.wav` para escuchar el resultado.

Aparte, 31 grupos de comprobaciones simulan los gestos en el lienzo. Sin `--headless`, comprueban además los shaders en la GPU.

## Licencias

El código fuente se publica con la [licencia MIT](LICENSE). Quedan fuera las ilustraciones de [`godot/art/`](godot/art/LICENSE.txt), los scripts que las dibujan, en [`tools/art/`](tools/art/LICENSE.txt), las imágenes de `docs/media/` y el vídeo de demostración: todos los derechos reservados.

Usa [Godot](https://godotengine.org) y [godot-cpp](https://github.com/godotengine/godot-cpp) (MIT), [miniaudio](https://miniaud.io) (dominio público o MIT-0) y la fuente Nunito ([OFL](godot/fonts/OFL.txt)), que conservan sus licencias. El timbre de los instrumentos se ajustó midiendo grabaciones CC0, que no se incluyen. Los avisos completos están en [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
