# CLAUDE.md — Chroma Orchestra (App de Pintura Musical Generativa)

## Visión del proyecto
App interactiva de pintura musical multiplataforma (prototipo en escritorio con Wacom Intuos; objetivo final Android e iOS). El usuario dibuja trazos luminosos estilo Flame Painter sobre fondo negro; cada trazo es un objeto vivo vinculado a una capa orquestal generativa sincronizada a un reloj maestro y una armonía global. En modo reproducción, deformar el lienzo manualmente (lápiz/dedo) o con moduladores anclados (remolinos) deforma visualmente solo los trazos cercanos y modula su audio en tiempo real.

## Stack fijo
- **Gráficos, Input y App:** **Godot 4.8 estándar** (renderer `Mobile`, `hdr_2d = true` para Bloom 2D). `GODOTCPP_API_VERSION` está fijada a `4.8` en `gdextension/CMakeLists.txt` (`godot-cpp` 10.0.1); si cambia una versión, cambian las dos.
  - Editor: `C:\Tools\Godot\Godot_v4.8-stable_win64.exe`
  - Consola: `C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe`
- **Audio y Motor Musical:** C++20 compilado vía CMake. `dsp_core` es una librería autónoma; la GDExtension (`godot-cpp`) la enlaza y usa `miniaudio` para la salida de baja latencia, independiente del hilo gráfico.
- **Compilador en Windows:** MSVC 2022, generador `Visual Studio 17 2022` x64, siempre mediante `CMakePresets.json`. No usar MinGW ni otras versiones de Visual Studio.
- **Instrumentos (timbre 100 % sintetizado, cero samples):** Piano, Violín, Viola, Cello, Arpa, Celesta, Clarinete, Fagot, Oboe. "Generativo" se refiere al timbre y a la adaptación armónica; los patrones rítmico-melódicos sí pueden ser importados.

## Reglas arquitectónicas innegociables
1. **Separación estricta de capas:** `dsp_core/` NO puede incluir headers de Godot, `godot-cpp` ni `miniaudio`. Debe compilar y pasar tests unitarios de forma autónoma. El dispositivo de audio vive en un target aparte.
2. **Audio Real-Time Safe:** Dentro de `process()` y del callback de audio está estrictamente prohibido: `new`, `delete`, `malloc`, `free`, `std::vector::push_back` con realocación, `std::mutex`, syscalls o logs. Toda memoria de voces, patrones y líneas de retardo se pre-asigna al arrancar.
3. **Comunicación Lock-Free:**
   - **Eventos discretos (UI → Audio):** crear/borrar trazo, cambiar progresión, etc., EXCLUSIVAMENTE por una cola SPSC lock-free. Un único hilo productor (el principal de Godot).
   - **Parámetros continuos (UI → Audio):** NUNCA por la cola. Un struct `LayerModulation` por capa con `std::atomic<float>` en `[0.0, 1.0]`: `filter_cutoff`, `reverb_send`, `tremolo`, `pitch_wobble`, `expression`; más `pan` en `[-1.0, 1.0]`. Solo importa el último valor. El hilo de audio los acota y los suaviza por muestra (one-pole) para evitar *clicks*.
   - **Canal de vuelta (Audio → UI):** `std::atomic` para la posición del reloj en beats y el número de voces activas.
   - **Memoria compartida:** slots fijos pre-asignados que se reutilizan. El hilo de audio marca un slot como libre; nunca lo libera con `free`/`delete`.
4. **Trazos vectoriales, nunca bitmaps:** Cada pincelada es un objeto `MusicalStroke` (spline, grosor, ID de instrumento, patrón rítmico-melódico relativo al acorde). Los efectos visuales se calculan en GPU mediante shaders deformados por un array de hasta 12 `ForceField` (manuales o automáticos). El peso de cada campo sobre cada capa se calcula en CPU con la MISMA fórmula de caída que el shader, según la distancia al trazo; cada `ForceField` declara qué parámetros de `LayerModulation` afecta.
5. **Presupuesto móvil:**
   - Máximo 12 capas simultáneas activas y **24 voces activas en total**.
   - **Robo de voces:** primero la voz en *release* con menor nivel; si no hay, la más antigua. La voz robada se apaga con un fundido de 5 ms, nunca de golpe.
   - Cada capa tiene FX ligeros de inserción (filtro SVF, trémolo AM, pitch wobble por delay modulado) y envíos (*sends*) a una única Reverb y un único Delay globales compartidos.
6. **Abstracción de entrada:** Toda interacción pasa por `stylus_input.gd` normalizando ratón, Wacom Intuos, Apple Pencil y pantalla táctil a `(pos, pressure, tilt, velocity, is_down)`.

## Contrato DSP (`dsp_core`)
- **Agnóstico del dispositivo:** punto de entrada único `process(float* interleaved_stereo, uint32_t frames)`. El render a `.wav` y el audio en vivo ejecutan exactamente el mismo código.
- **Formato:** `float32` estéreo intercalado, `sample_rate` variable (48 kHz por defecto) y bloques de tamaño variable. Cambiar el `sample_rate` exige volver a llamar a `prepare()` con el audio detenido.
- **Tiempo:** el reloj cuenta muestras (sin deriva) y los eventos se disparan con precisión de muestra. El resultado no puede depender del tamaño de bloque.
- **Denormales:** FTZ/DAZ activo dentro de `process()`.
- **Tests mínimos:** afinación, cero NaN/Inf/clipping/clicks, invarianza entre bloques de 64 y 512 y cero asignaciones en `process()`.

## Requisitos de audio móvil (NO implementar hasta el hito móvil)
- **Interrupciones:** pausar y reanudar limpiamente ante llamadas, alarmas o Siri (`AVAudioSession` / *audio focus*).
- **Cambios de ruta:** auriculares y Bluetooth pueden cambiar `sample_rate` y tamaño de buffer; hay que reabrir el dispositivo y volver a llamar a `prepare()`.
- **Segundo plano:** detener el dispositivo al pasar a background y restaurarlo al volver.
- **Audio nativo de Godot:** desactivarlo (driver `Dummy`) para que no compita por el dispositivo ni por la sesión de audio.

## Convenciones de trabajo con Claude Code
- Trabajar siempre por **cortes verticales pequeños**. No generar pantallas, menús ni los 9 instrumentos a la vez si el hito activo no lo pide.
- Antes de escribir código complejo, proponer un plan breve (máx. 8 líneas) con los archivos que se van a crear/tocar.
- Cada cambio en `dsp_core/` debe incluir un test ejecutable (o render corto a `.wav` para inspección) antes de integrarlo en Godot.
- **Compilar y probar:** `cmake --preset msvc2022`, `cmake --build --preset release` y `ctest --preset release`; con `-j 9` van en paralelo. Los renders quedan en `out/`: `test_viola.wav`, `test_capas.wav` (los cinco patrones con viola), `test_ensemble_5.wav` (los cinco papeles con su instrumento) y un solo de `cello`, `harp`, `clarinet` y `celesta`.
  - La primera compilación incluye `godot-cpp` y tarda unos dos minutos. Para iterar solo en el audio: `cmake --preset msvc2022 -DCHROMA_BUILD_GDEXTENSION=OFF` (queda en caché; volver a `ON` para la DLL).
  - La DLL se genera en `godot/bin/` y no se versiona; `chroma.gdextension` sí. Solo existe la variante `template_debug` (editor y ejecución desde él); exportar exigirá `template_release`. Cerrar Godot antes de recompilar.
- **Comprobar en Godot:** en un clon nuevo hay que registrar antes la extensión con `<consola> --headless --path godot --editor --quit-after 300` (no usar `--import`: Godot 4.8 se cierra con un fallo de segmentación si el editor termina justo después de cargar por primera vez cualquier extensión con clases). Después, `<consola> --headless --path godot --script res://tests/audio_bridge_check.gd` prueba el puente en silencio con el dispositivo real, y `--script res://tests/main_canvas_check.gd` simula los gestos del lienzo con un puente falso. Este último, sin `--headless`, compila además el shader en la GPU y compara su deformación con la de la CPU (`-- --shots=<carpeta>` guarda capturas): pasarlo así tras tocar `stroke_deform.gdshader` o `force_field.gd`. Con `-- --only=trazos`, `-- --only=capas` y `-- --only=remolinos` se pasa por grupos, que pueden ir en paralelo. No mover el ratón sobre la ventana mientras tanto: puede dar fallos falsos.

## Armonía y patrones
- **La progresión gobierna:** `HarmonyEngine` mantiene un único acorde global. Las progresiones importadas alimentan ese acorde global; no suenan como una capa más.
- **Patrones relativos:** los patrones de capa NUNCA guardan notas MIDI absolutas. Cada evento es `(start_beat, duration_beat, nota_relativa, velocity)` y el patrón añade `length_beats` y `mode`.
- **Nota relativa:** `(ref, degree, octave, alteration)`, siempre respecto a la fundamental del acorde activo:
  - `ChordTone`: `degree` indexa las notas del acorde (0 = fundamental, 1 = tercera, 2 = quinta…).
  - `ScaleStep`: `degree` cuenta pasos diatónicos en la escala del acorde (0 = fundamental). Para notas de paso.
- **Modo obligatorio:** cada patrón se etiqueta como `CMajor` o `AMinor`; la carpeta de origen mezcla ambos.
- **Polifonía:** hasta 6 notas simultáneas por capa desde la arquitectura base, dentro del límite global de voces. Los vientos (Clarinete, Fagot, Oboe) son monofónicos, o *divisi* de 2 como máximo.

## Ingesta MIDI (Unison MIDI Blueprint)
- **Licencia:** Unison MIDI Blueprint se usa SOLO para prototipado local. Ni los `.mid` ni los patrones derivados se suben al repositorio ni se redistribuyen en una versión pública, que deberá llevar patrones propios o con licencia compatible.
- **Pipeline offline (`tools/`):** los patrones se importan offline mediante scripts en Python (`mido`), leyendo ÚNICAMENTE las carpetas `01 - C Major - A Minor` (transposición en tiempo real en C++). El script convierte cada nota a su forma relativa según el acorde de origen.
- **Regla estricta de contexto:** Claude Code NUNCA debe ejecutar `ls -R` ni abrir archivos `.mid` directamente; toda inspección o conversión de la librería se hace mediante scripts Python cortos.

## Slice 1, completado ("Un trazo, un sonido, una deformación")
- [x] **Slice 1a — `dsp_core` offline:** CMake, `MasterClock` (120 BPM), `HarmonyEngine` (La menor), `MidiPattern`, `BowedStringVoice` (sección de 3 violas), caja por convolución (`viola_body_ir.h`, IR extraída de muestras CC0 con `tools/extract_body_ir.py`), SVF, envío a Reverb, bus maestro con limitador, `dsp_test` y `test_viola.wav`. Sin Godot ni `miniaudio`.
- [x] **Slice 1b — Audio en vivo y puente:** Godot 4.8, `audio_device/` (`miniaudio`, cola SPSC y slots de trazos; tests con backend nulo), GDExtension `AudioBridge` (`start_audio`, `stop_audio`, `set_playing`, `add_demo_stroke`, `update_layer_modulation`, `get_clock_beat`) y escena `audio_smoke_test.tscn`.
- [x] **Slice 1c — Trazo y deformación:** `main_canvas.tscn` (escena principal) con Bloom 2D, `stylus_input.gd`, `MusicalStroke` (cinta de triángulos cada 8 px) y `stroke_deform.gdshader`. En Play, `ManualForceField` (índice 0 de 12) deforma el trazo y modula filtro, reverb y expresión. `AudioBridge` gana `remove_stroke`.

## Slice 2, completado ("Varios trazos vivos"), probado con la Wacom a 12/12 capas
- **Motor:** 12 capas con paneo de potencia constante, trémolo y wobble (`mod_delay.h`). Altas y bajas con fundido de 25/30 ms; una capa nueva retoma las notas ya empezadas (`join_pattern`), así que suena al momento sin mover el reloj. Al sustituir una capa, la nueva espera a que la anterior se apague.
- **Patrones propios:** `stroke_patterns.h`, uno por papel y franja de registro: 0 bajo, 1 colchón, 2 arpegio, 3 canto, 4 ostinato. El colchón usa solo 2 voces para que 12 capas quepan en las 24. El orden y los colores se repiten en `stroke_palette.gd`.
- **Lienzo:** la capa nace en `pointer_down` (desactivable con "Al tocar") y la presión modula su expresión mientras se dibuja. Un trazo de menos de 20 px se descarta. Espacio o el botón derecho mantenidos deforman temporalmente.
- **Gesto:** empuje → filtro y reverb; velocidad → trémolo y wobble; presión → intensidad del campo y expresión.
- **No tocar sin pedirlo:** la curva de presión y el comportamiento de `stylus_input.gd` están validados con la Wacom.

## Slice 3, completado ("Remolinos anclados"), probado a mano: mover, borrar y solapar varios
- **Campo:** `vortex_field.gd` gira el lienzo alrededor de su centro (`twist`, en radianes) y se aprieta y afloja siguiendo `get_clock_beat()`; en pausa se queda quieto. Filtro, reverb, trémolo y wobble crecen con el giro. El tamaño marca el ciclo: 2, 4 u 8 beats.
- **Gesto (`vortices.gd`, botón de la espiral):** tocar un hueco crea (arrastrar da el tamaño), arrastrar el núcleo mueve y tocarlo borra. Hasta 11: el índice 0 sigue siendo el gesto manual. Deshacer y Limpiar los incluyen.
- **Shader:** los giros se encadenan (sumados, plegarían los trazos) y los arrastres se suman. El audio usa siempre la distancia al trazo en reposo.
- **Al pintar:** los remolinos no actúan sobre el trazo en curso (`vortex_influence`), para que la tinta siga al lápiz; entran al soltar.

## Slice 4a, completado ("Cinco instrumentos", solo `dsp_core`), escuchado y aprobado
- **Papeles (`role_layers.h`):** 0 cello (una octava por debajo de su patrón), 1 viola, 2 arpa, 3 clarinete, 4 celesta. Los patrones son los de `stroke_patterns.h`.
- **Motor:** `LayerConfig::instrument` elige la voz. Cada slot tiene ya creadas las cinco (`IInstrumentVoice`) y el FIR de caja va por capa, solo en viola, cello y arpa.
- **Medidas y ajustes:** `instrument_profiles.h` lo genera `tools/extract_instruments.py` con muestras CC0 (la celesta sale del glockenspiel) y no se edita a mano. Lo ajustado de oído está en cada voz; los modos graves del cello, en `engine.cpp`.
- **No tocar sin pedirlo:** la viola, idéntica bit a bit a la del Slice 2. Al cello no se le añade brillo con más sierra (suena a sinte): su presencia sale de la resina.
- **Volumen:** los cuatro nuevos, calibrados en dB(A) con la viola; la celesta, 3 dB por debajo. Lo comprueba el grupo `volumen` de `dsp_test`.

## Slice 4b, completado ("Cinco instrumentos en el lienzo"), probado con la Wacom y los remolinos
- **Puente:** `add_stroke` usa `role_layer(pattern_id)`; misma firma. `add_demo_stroke` sigue siendo la viola.
- **Voces:** hay un slot de fundido por voz (`kFadeSlots = kMaxVoices`). Con los 8 de antes, 12 capas atacando a la vez perdían notas enteras. Lo comprueba el grupo `lienzo` de `dsp_test`: cada capa, oída a través de la mezcla llena, conserva el nivel que tiene sola.
- **Filtro (`role_sound.gd`):** reposo y tope por instrumento. Lápiz, gesto y remolinos no suman un corte fijo: abren una parte (`opening`, de 0 a 1) de ese recorrido.
- **Arpa y celesta:** `expression` solo decide el timbre al atacar; a cambio, sus pesos de reverb, trémolo y wobble son algo mayores.
- **Interfaz:** `stroke_palette.gd` nombra los instrumentos; salen en los tooltips y en una etiqueta junto a la paleta.
- **No tocar sin pedirlo:** los valores de `role_sound.gd` están validados con la Wacom.
- **DLL:** Release y Debug escriben el mismo archivo en `godot/bin/`. Para probar en Godot, compilar Release en último lugar; para los tests en Debug basta `cmake --build --preset debug --target dsp_test`.
- **Tests del lienzo:** un lápiz a fondo se simula con presión 0,99; 1,0 exacto se interpreta como ratón.

## Slice 5, completado ("Muchos trazos, 12 capas"), probado con la Wacom y los remolinos
Solo lienzo: ni `dsp_core` ni el puente cambian.
- **Trazos y capas:** hasta 128 trazos, cada uno con su geometría y su deformación. Los cercanos del mismo color comparten capa (`audio_layer.gd`); el reparto está en `layer_pool.gd`.
- **Reparto:** como mucho 3 capas por color, y siempre queda una ranura libre por cada color sin usar. Un trazo se une si empieza a menos del 24 % del ancho de la pincelada que abrió la capa, o si no puede abrir otra; entonces va a la más cercana de su color. No medir desde cualquier trazo del grupo: se encadenan y todo un color acaba en una capa.
- **Sonido del grupo:** el pico de cada parámetro entre sus trazos y paneo en el centroide, ponderado por longitud. Unirse da un acento de expresión (+0,15, decae) y una presencia que crece con los trazos hasta +0,10. Un trazo solo suena como en el Slice 4b.
- **Deshacer:** quita un trazo; la capa se apaga (`remove_stroke`) solo con el último.
- **Contador:** trazos totales; las capas `X/12`, en su tooltip.
- **Coste:** cada trazo guarda su distancia a los campos quietos. Con 128 trazos y 11 remolinos, unos 2 ms de CPU por fotograma en el PC.
- **No tocar sin pedirlo:** el reparto, la distancia de unión (`JOIN_DISTANCE`), el acento y la presencia están validados con la Wacom.

## Hito actual: Slice 6, patrones importados de Unison MIDI (alcance por confirmar)
**Punto de partida:** los cinco patrones son propios y fijos (`stroke_patterns.h`), sobre una única progresión Am-F-Dm-E. No hay importador ni forma de cargar patrones en marcha. `AudioDevice::add_stroke` ya acepta cualquier `LayerConfig`; es `AudioBridge::add_stroke` quien solo ofrece los cinco de `role_layer`.
- [ ] **Antes de empezar:** pedir al usuario la ruta de la librería y confirmar qué se importa primero (patrones, progresiones o ambos) y cómo se eligen en el lienzo. `mido` no está instalado en el Python del sistema.
- [ ] **Patrón y capas compartidas:** el patrón es de la capa, no del trazo: los trazos que se unen a una capa suenan con el suyo. Si el lienzo deja elegir patrón, decidir con el usuario qué pasa al pintar con otro patrón del mismo color cerca de una capa (hoy `layer_pool.gd` solo mira color y distancia, con 3 capas por color).
- [ ] **Importador (`tools/`):** script corto con `mido` que convierta las notas a `RelativeNote` según el acorde de origen y etiquete `CMajor` o `AMinor`. Probarlo primero con unos pocos archivos.
- [ ] **Licencia:** los patrones derivados tampoco se versionan. Su carpeta de salida debe estar en `.gitignore` antes de generar nada (hoy solo cubre `*.mid` y `*.midi`), se cargan como datos y no como header, y sin ellos la app debe seguir con los patrones propios.
- [ ] **Límites del motor:** 128 eventos por patrón (`MidiPattern::kMaxEvents`), 16 acordes por progresión (`HarmonyEngine::kMaxSteps`) y acordes de 4 notas como máximo. El importador debe avisar de lo que no quepa, no recortarlo en silencio.
- [ ] **Polifonía:** los papeles actuales gastan 1 o 2 voces por capa para que 12 capas quepan en 24. Un patrón importado más denso necesita un `max_polyphony` acorde; pasar el grupo `lienzo` con ellos.
- [ ] **Progresiones:** `set_progression` solo es válido con el audio detenido y ni `AudioDevice` ni `AudioBridge` lo exponen. Cambiarla en marcha exige un evento nuevo en la cola SPSC.
