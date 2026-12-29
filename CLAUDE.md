# CLAUDE.md — Chroma Orchestra (App de Pintura Musical Generativa)

## Visión del proyecto
App interactiva de pintura musical multiplataforma (prototipo en escritorio con Wacom Intuos; objetivo final Android e iOS). El usuario dibuja trazos luminosos estilo Flame Painter sobre fondo negro; cada trazo es un objeto vivo vinculado a una capa orquestal generativa sincronizada a un reloj maestro y una armonía global. En modo reproducción, deformar el lienzo con el lápiz o el dedo deforma visualmente solo los trazos cercanos y modula su audio en tiempo real.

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
   - **Parámetros continuos (UI → Audio):** NUNCA por la cola. Un struct `LayerModulation` por capa con `std::atomic<float>` en `[0.0, 1.0]`: `filter_cutoff`, `reverb_send`, `tremolo`, `pitch_wobble`, `expression`, `send_water`, `send_echo`, `send_breeze`; más `pan` en `[-1.0, 1.0]` y su apertura `spread` en `[0.0, 1.0]`. Aparte, un nivel por instrumento (`Engine::instrument_level`, de 0 a 1,35). Solo importa el último valor. El hilo de audio los acota y los suaviza por muestra (one-pole) para evitar *clicks*.
   - **Canal de vuelta (Audio → UI):** `std::atomic` para la posición del reloj en beats, el número de voces activas, la etiqueta de la escena que suena (`scene_tag`), los beats que lleva (`scene_beat`) y el nivel reciente de cada capa (`layer_level`).
   - **Memoria compartida:** slots fijos pre-asignados que se reutilizan. El hilo de audio marca un slot como libre; nunca lo libera con `free`/`delete`.
4. **Trazos vectoriales, nunca bitmaps:** Cada pincelada es un objeto `MusicalStroke` (spline, grosor, ID de instrumento, patrón rítmico-melódico relativo al acorde). Los efectos visuales se calculan en GPU mediante shaders deformados por un array de hasta 41 `ForceField` (`MAX_FIELDS`): hoy, el gesto manual y sus reflejos. El peso de cada campo sobre cada capa se calcula en CPU con la MISMA fórmula de caída que el shader, según la distancia al trazo; cada `ForceField` declara qué parámetros de `LayerModulation` afecta.
5. **Presupuesto móvil:**
   - Máximo 12 capas simultáneas activas y **24 voces activas en total**.
   - **Robo de voces:** primero una de un instrumento con el nivel a 0; luego una voz espejo (Slice 12b), la de menor nivel; después, la voz en *release* con menor nivel; si no hay, la más antigua. La voz robada se apaga con un fundido de 5 ms, nunca de golpe.
   - Cada capa tiene FX ligeros de inserción (filtro SVF, trémolo AM, pitch wobble por delay modulado) y envíos (*sends*) a buses globales compartidos: una única Reverb (el Agua del Slice 12 entra por ella), un único Delay (Eco) y un chorus (Brisa). Ningún otro efecto por capa.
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
- **Cuidar el contexto:**
  - No leer `docs/HISTORY.md` (el detalle de los slices ya hechos) salvo que se pida. Lo vigente está aquí y en `docs/ROADMAP.md`.
  - Los archivos grandes (`dsp_test.cpp`, `main_canvas_check.gd`, `engine.cpp`, `breath.cpp`, `painting.gd`, `main_canvas.gd`…) no se leen enteros: primero se busca el símbolo o la sección y después se lee solo ese rango.
- Trabajar siempre por **cortes verticales pequeños**. No generar pantallas, menús ni los 9 instrumentos a la vez si el hito activo no lo pide.
- Antes de escribir código complejo, proponer un plan breve (máx. 8 líneas) con los archivos que se van a crear/tocar.
- Cada cambio en `dsp_core/` debe incluir un test ejecutable (o render corto a `.wav` para inspección) antes de integrarlo en Godot.
- **Compilar y probar:** `cmake --preset msvc2022`, `cmake --build --preset release` y `ctest --preset release`; con `-j 9` van en paralelo. Los renders quedan en `out/`: `test_viola.wav`, `test_capas.wav` (los cinco patrones con viola), `test_ensemble_5.wav` (los cinco papeles con su instrumento) un solo de `cello`, `harp`, `clarinet` y `celesta`, `test_scene_<escena>.wav`, `test_scene_transition.wav` y `test_breath_<escena>_60s.wav`, `test_gesture_contrast.wav`, `test_gesture_ensemble.wav`, `test_held_build_60s.wav`, `test_slice11_tools_and_mask.wav`, `test_slice12_fx.wav`, `test_slice12b_mirror.wav`, `test_slice13_suite.wav`, `test_slice13_pedal.wav`, `test_slice14a_export.wav` y `test_slice17_chopin.wav` (estos doce, con respiración; los demás, sin ella), `test_slice19a_arco.wav`, `test_slice19b_cinta.wav`, `test_slice19c_bucle.wav`, `test_slice20a_gotas.wav`, `test_slice21a_viola.wav` y `test_slice21c_soplo.wav`. En Debug, `ctest` tarda unos seis minutos.
  - La primera compilación incluye `godot-cpp` y tarda unos dos minutos. Para iterar solo en el audio: `cmake --preset msvc2022 -DCHROMA_BUILD_GDEXTENSION=OFF` (queda en caché; volver a `ON` para la DLL).
  - La DLL se genera en `godot/bin/` y no se versiona; `chroma.gdextension` sí. Solo existe la variante `template_debug` (editor y ejecución desde él); exportar una versión final exigirá `template_release`. Cerrar Godot antes de recompilar.
  - **Android (Slice 22a):** `cmake --preset android-arm64`, `cmake --build --preset android` y `python tools/export_apk.py`, que deja `out/chroma_pruebas.apk` (con las escenas importadas: no se comparte). El público es `--without-scenes`: `out/chroma_orchestra.apk`. SDK y NDK 29.0.14206865, en `C:\Tools\Android\sdk`; hace falta `ninja` en el PATH. Compilar también para Android tras tocar C++: Clang rechaza cosas que MSVC deja pasar.
- **Comprobar en Godot:** en un clon nuevo hay que registrar antes la extensión con `<consola> --headless --path godot --editor --quit-after 300` (no usar `--import`: Godot 4.8 se cierra con un fallo de segmentación si el editor termina justo después de cargar por primera vez cualquier extensión con clases). Después, `<consola> --headless --path godot --script res://tests/audio_bridge_check.gd` prueba el puente en silencio con el dispositivo real, y `--script res://tests/main_canvas_check.gd` simula los gestos del lienzo con un puente falso. Este último, sin `--headless`, compila además el shader en la GPU y compara su deformación con la de la CPU (`-- --shots=<carpeta>` guarda capturas): pasarlo así tras tocar `stroke_deform.gdshader`, `canvas_day.gdshader`, `shaders/backgrounds/`, `shaders/strokes/`, `force_field.gd` o `field_group.gd`. Con `-- --only=<grupo>` (`trazos`, `grosor`, `capas`, `herramientas`, `matices`, `espejo`, `escenas`, `biomas`, `portada`, `gestos`, `goma`, `fondos`, `papel`, `paisaje`, `grafito`, `arranque`, `equilibrio`, `cinta`, `repeticion`, `obras`, `rehacer`, `cuaderno`, `pieza`, `ola`, `ventana`, `arco`, `vuelta`, `apagar`, `gotas`, `seda` o `soplo`) se pasa por grupos (varios seguidos, con comas), que sin ventana pueden ir en paralelo; con GPU, nunca dos ventanas a la vez y siempre con `timeout`. No mover el ratón sobre la ventana mientras tanto: puede dar fallos falsos. El vídeo, con `<consola> --path godot --script res://tests/video_check.gd -- --out=<ruta completa>.mp4`.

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
- **Pipeline offline (`tools/`):** `import_progressions.py` (`mido`, en el Python del sistema) lee ÚNICAMENTE las carpetas `01 - C Major - A Minor` y guarda cada acorde como fundamental, bajo, notas y duración.
- **Dónde se guarda:** fuera del repositorio, en la carpeta de documentos que da Windows (`SHGetKnownFolderPath`, la misma que usa Godot); nunca escribir `Documents` a mano. El script se niega a escribir dentro de cualquier repositorio Git; `*.chroma-scene` en `.gitignore` es la segunda barrera.
- **Leer las notas, no los nombres:** los nombres de archivo omiten extensiones y repeticiones. Solo sirven de pista para la fundamental.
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

## Slice 3, retirado ("Remolinos anclados")
Los sustituyen los matices del Slice 12. Donde un slice hable de remolinos o de `twist`, ya no existen. De los `ForceField` solo se usa el gesto manual, en el índice 0, y sus reflejos (Slice 12b).

## Slice 4a, completado ("Cinco instrumentos", solo `dsp_core`), escuchado y aprobado
- **Papeles (`role_layers.h`):** 0 cello (una octava por debajo de su patrón), 1 viola, 2 arpa, 3 clarinete, 4 celesta. Los patrones son los de `stroke_patterns.h`.
- **Motor:** `LayerConfig::instrument` elige la voz. Cada slot tiene ya creadas las cinco (`IInstrumentVoice`) y el FIR de caja va por capa, solo en viola, cello y arpa.
- **Medidas y ajustes:** `instrument_profiles.h` lo genera `tools/extract_instruments.py` con muestras CC0 (la celesta sale del glockenspiel) y no se edita a mano. Lo ajustado de oído está en cada voz; los modos graves del cello, en `engine.cpp`.
- **No tocar sin pedirlo:** la viola, idéntica bit a bit a la del Slice 2 pasado el roce del ataque (Slice 13b). Al cello no se le añade brillo con más sierra (suena a sinte): su presencia sale de la resina.
- **Volumen:** los cuatro nuevos, calibrados en dB(A) con la viola; la celesta, 3 dB por debajo. Lo comprueba el grupo `volumen` de `dsp_test`.

## Slice 4b, completado ("Cinco instrumentos en el lienzo"), probado con la Wacom y los remolinos
- **Puente:** `add_stroke` usa `role_layer(pattern_id)`; misma firma. `add_demo_stroke` sigue siendo la viola.
- **Voces:** hay un slot de fundido por voz (`kFadeSlots = kMaxVoices`). Con los 8 de antes, 12 capas atacando a la vez perdían notas enteras. Lo comprueba el grupo `lienzo` de `dsp_test`: cada capa, oída a través de la mezcla llena, conserva el nivel que tiene sola.
- **Filtro (`role_sound.gd`):** reposo y tope por instrumento. Lápiz, gesto y remolinos no suman un corte fijo: abren una parte (`opening`, de 0 a 1) de ese recorrido.
- **Arpa y celesta:** `expression` solo decide el timbre al atacar; a cambio, sus pesos de reverb, trémolo y wobble son algo mayores.
- **Interfaz:** `stroke_palette.gd` nombra los instrumentos; salen en los avisos y en una etiqueta junto a la paleta.
- **No tocar sin pedirlo:** los valores de `role_sound.gd` están validados con la Wacom.
- **DLL:** Release y Debug escriben el mismo archivo en `godot/bin/`. Para probar en Godot, compilar Release en último lugar; para los tests en Debug basta `cmake --build --preset debug --target dsp_test`.
- **Tests del lienzo:** un lápiz a fondo se simula con presión 0,99; 1,0 exacto se interpreta como ratón.

## Slice 5, completado ("Muchos trazos, 12 capas"), probado con la Wacom y los remolinos
Solo lienzo: ni `dsp_core` ni el puente cambian.
- **Trazos y capas:** hasta 128 trazos, cada uno con su geometría y su deformación. Los cercanos del mismo color comparten capa (`audio_layer.gd`); el reparto está en `layer_pool.gd`.
- **Reparto:** como mucho 3 capas por color, y siempre queda una ranura libre por cada color sin usar. Un trazo se une si empieza a menos del 24 % del ancho de la pincelada que abrió la capa, o si no puede abrir otra; entonces va a la más cercana de su color. No medir desde cualquier trazo del grupo: se encadenan y todo un color acaba en una capa.
- **Sonido del grupo:** el pico de cada parámetro entre sus trazos y paneo en el centroide, ponderado por longitud. Unirse da un acento de expresión (+0,15, decae) y una presencia que crece con los trazos hasta +0,10. Un trazo solo suena como en el Slice 4b.
- **Deshacer:** quita un trazo; la capa se apaga (`remove_stroke`) solo con el último.
- **Contador:** trazos totales; las capas (`X de 12 grupos`), en su aviso.
- **Coste:** cada trazo guarda su distancia a los campos quietos. Con 128 trazos y 11 remolinos, unos 2 ms de CPU por fotograma en el PC.
- **No tocar sin pedirlo:** el reparto, la distancia de unión (`JOIN_DISTANCE`), el acento y la presencia están validados con la Wacom.

## Slice 6, completado («Escenas»), probado con la Wacom
Una escena es una progresión más un tempo. Al elegirla cambia la armonía de todo lo pintado y los trazos siguen vivos. **Unison MIDI Blueprint solo trae acordes** (1.000 progresiones y 1.980 acordes sueltos en Do mayor / La menor): no hay melodías, bajos ni arpegios que importar, así que los patrones siguen siendo propios. El patrón depende del color, no del trazo: `layer_pool.gd` no cambia.

### Slice 6a, completado: armonía por escenas (`dsp_core`, `audio_device` y `tools/`), escuchado y aprobado
- **Flujo:** `SceneSpec` (acordes y tempo) → `arrange_scene()` → `Scene` (armonía y las cinco partes ya escritas como `MidiPattern` relativos). El arreglador usa memoria dinámica: SOLO en el hilo de control. El de audio copia la `Scene` y la toca.
- **Acorde:** `make_chord()` recibe fundamental, bajo y notas (hasta 7), y deduce la escala con la tonalidad. `Chord::tones` son pasos de esa escala: caben *sus*, novenas y alteraciones.
- **Reparto:** cello, el bajo real; viola, 2 voces (3 si más de la mitad de los acordes tiene 3 notas o más aparte del bajo) con el mínimo movimiento, las notas guía primero y sin doblar el bajo; arpa, el acorde completo; clarinete, canto nuevo por acorde; celesta, los colores. Ninguna nota cruza un cambio de acorde si no pertenece también al siguiente.
- **Cambio en marcha:** `AudioDevice::set_scene` → `Engine::set_scene`, que espera a la siguiente frontera de 4 beats y cambia a la vez armonía, tempo y patrones. En pausa entra en el acto. Las capas con `LayerConfig::role` adoptan la parte de la escena; las demás conservan su patrón.
- **Escenas propias (`own_scenes.h`):** 0 Brasas (La menor, 120), 1 Alba (Re mayor, 96), 2 Bruma (Fa dórico, 60), 3 Marea (Mi menor, 108) y 4 Constelación (La♭ lidio, 80).
- **No tocar sin pedirlo:** el voice-leading, las inversiones y la transición entre escenas están aprobados de oído. Brasas usa los patrones escritos a mano de `role_layer()`, no el arreglador. `dsp_test` compara la huella de `test_viola`, `test_capas` y `test_ensemble_5` con la aprobada (desde el Slice 13b, la suya).
- **Importador:** `python tools/import_progressions.py <archivos .mid>` escribe `*.chroma-scene` en `<Documentos>/Chroma Orchestra/scenes`; `dsp_test <salida.wav> escena <archivo>` lo renderiza. Tests: `python tools/test_import_progressions.py`.

### Slice 6b, completado: respiración y variación generativa (`dsp_core`), escuchado y aprobado
**Por qué:** los bucles sonaban al 100 % de ocupación y saturaban al oído en menos de un minuto.
- **`LayerBreath` (`breath.h`):** una por capa con papel. Convierte su parte, que es un bucle, en notas decididas ventana a ventana (compás, frase o pulso). El arreglador y los patrones no cambian; las capas con `role = -1` no respiran.
- **Papeles:** cello, dinámica y un respiro de hasta 80 ms antes del cambio de acorde; viola, algún compás contenido o una voz que entra tarde mientras otra sostiene; arpa, ~80 % de las corcheas y cuatro dibujos sobre las notas escritas; clarinete, frases de 2-4 compases y silencios de 2-4; celesta, ~32 % de los pulsos y notas de color (en las tríadas, también la 7.ª y la 9.ª de la escala).
- **Clarinete:** la primera frase es el canto escrito; las demás se componen en el hilo de audio (ritmo, contorno y línea de menor coste) y nunca repiten una de las 8 últimas.
- **Azar:** cada decisión es un hash de semilla, vuelta y nota. `Engine::set_variation(activa, semilla)`: semilla fija en los tests; `AudioDevice` sortea una al crearse y cada capa deriva la suya.
- **Sin variación:** `set_variation(false)` toca lo escrito, bit a bit. Así corren los tests anteriores (`make_empty_engine()`); con respiración, `make_breathing_engine()`.
- **Tacto:** una capa nace siempre en fase activa y suena ya. Un trazo que se une a otra capa manda `touch_layer` por la cola y la despierta. Agitarla (trémolo, wobble o cambios de expresión y filtro) acorta el descanso del clarinete, con un mínimo de 2 beats, y anima la celesta; bajo un remolino fijo, el clarinete sigue descansando.
- **Tests:** grupos `respira` (reglas, con 40 semillas por escena), `tacto` (con audio), `minuto0` y `minuto3`. Renders de 60 s: `test_breath_brasas_60s.wav` y `test_breath_marea_60s.wav`; el de una escena importada, a mano: `dsp_test out/test_breath_extended_60s.wav minuto <archivo>`.
- **No tocar sin pedirlo:** las densidades, los ciclos del clarinete y la 7.ª y la 9.ª de la celesta sobre tríadas están aprobados de oído (constantes al principio de `breath.cpp`).

### Slice 6c, completado: lo que se toca (Godot), probado con la Wacom
- **Aviso del motor:** `Scene::tag` vuelve en `EngineFeedback::scene_tag` al entrar la escena. Es el único cambio en `dsp_core`; `AudioDevice` no cambia. El puente mete en la etiqueta el id y un contador, para distinguir dos peticiones de la misma escena.
- **Puente:** `get_scenes()`, `load_scene(texto)` (vacío si no sirve), `set_scene(id)`, `get_active_scene()` y `get_pending_scene()` (-1 si no hay). Ids 0-4, las propias; después, las importadas.
- **Biblioteca (`scene_library.gd`):** lee los `*.chroma-scene` de Documentos y omite sin error lo que no sirva. Aquí están el shader y los colores de cada criatura. El Slice 8 las agrupa por bioma.
- **Tira (`ui/scene_strip.gd`) y tarjetas (`ui/scene_card.gd`):** botón junto a Pausa. Cada criatura está dormida en reposo, despierta al acercar el lápiz, salta en cola con un anillo que se cierra en la frontera y se mece si suena. Desde el Slice 8 hay una tarjeta por bioma, no por escena.
- **Shaders (`shaders/scenes/`):** uno por criatura, entre `card_base.gdshaderinc` y `card_body.gdshaderinc` (volumen, cara, marco y estados). La tira no recibe Bloom: el resplandor es del shader. Calculan en sRGB y pasan a lineal al final; `E` es una constante reservada en Godot 4.8.
- **Paletas (`stroke_palette.gd`):** cinco colores por escena, con el cello siempre el más oscuro y la celesta el más claro; los géneros sin criatura la generan de su tono. Al entrar la escena, los trazos vivos y los botones cambian de color en una ola que sale de la tarjeta.
- **Fuente:** Nunito (`fonts/`, licencia OFL incluida).
- **Tests:** grupo `escenas` del lienzo, con una carpeta temporal de escenas inventadas; nunca usa la del usuario.
- **No tocar sin pedirlo:** la estética de las tarjetas (ojitos, criaturas, flores) y las paletas, aprobadas sobre boceto y validadas con la Wacom.

## Slice 7, completado («Composición por gesto y goma»), probado con la Wacom
La forma del trazo decide cómo toca su capa, sin controles técnicos a la vista.
- **Medida (`stroke_gesture.gd`):** una sola vez, al levantar el lápiz. Altura → registro (centro 0, extremos ±7); tamaño → velocidad (corto 2x, medio 1x, largo 0,5x); sinuosidad → densidad (recto 0,1, curva suave 0,5, rizado 1). El tamaño combina recorrido y extensión, para que un rizo pequeño cuente como corto. Mientras se dibuja, la capa suena neutra.
- **Contrato:** `LayerGesture{register_shift, time_scale, density}` (`gesture.h`). Va por la cola SPSC: `AudioBridge.set_layer_gesture` → `AudioDevice` → `Engine::set_gesture`. Al hilo de audio solo llegan los tres números. `limit_gesture()` los acota; cello y viola, solo 0,5x o 1x.
- **Cuándo entra:** registro y velocidad, en la siguiente corchea; la densidad, solo en las notas aún por decidir.
- **Registro:** se sube por las notas del acorde vigente (±7 = una octava exacta) dentro de `gesture_range()`. El cello solo se mueve por octavas, porque lleva el bajo real; en Brasas ya está en la más grave, así que abajo suena como en el centro.
- **Velocidad:** la armonía va siempre a su paso. A 0,5x, cello y viola ligan las notas que se repiten o son comunes entre acordes; donde el bajo cambia cada 2 beats (Marea), el cello no nota diferencia.
- **Neutro (0, 1, 0,5):** idéntico bit a bit al Slice 6. `dsp_test` compara además la huella de los dos renders de 60 s y del lienzo lleno con respiración. Una decisión nueva usa índices de azar nuevos; no reordenar ni reutilizar los existentes.
- **Trazo ancla:** el primero de la capa fija registro, velocidad y densidad inicial. Los que se unen solo suben la densidad (`BLOOM`) y la despiertan. Uno lejano, en X o en Y, abre otra capa con lo suyo; `JOIN_DISTANCE` no ha cambiado.
- **Goma:** botón de la barra o lápiz invertido, que no cambia de herramienta. Borra trazos enteros (desde el Slice 10, por trozos) donde se ven, también deformados por un remolino. Con el último trazo se apaga la capa y se libera su ranura; si quedan otros, sigue con menos presencia y densidad.
- **Deshacer:** devuelve de una vez todo lo borrado en una pasada, con su capa, su registro y los colores de la escena actual. Limpiar también se deshace: es una pasada de goma que se lo lleva todo (`wipe()`), y al volver cada capa manda un solo aviso, porque en la cola del audio caben 64.
- **Tests:** grupos `gesto`, `compas`, `borrar`, `contraste` y `mezcla7` de `dsp_test` (los dos últimos escriben los renders) y `gestos` y `goma` del lienzo.
- **No tocar sin pedirlo:** los umbrales de `stroke_gesture.gd`, la respuesta musical del trazo y la goma están validados con la Wacom.

## Slice 8, completado («Biomas por género y bienvenida»), probado con la Wacom
Cada género importado es un bioma: una criatura, una paleta y un tempo. Solo `tools/` y Godot: ni `dsp_core` ni el puente cambian.
- **Importador:** `python tools/import_progressions.py --library "<carpeta del pack>"` elige 8 progresiones variadas por género (4 mayores y 4 menores). Conserva y reescribe las que ya estén en la carpeta, y repetirlo da el mismo lote. Cada elegida pasa por `dsp_test` en Release; si el arreglador no puede tocarla o satura, se cambia por otra. También admite `--genre`, `--per-genre` y `--check`.
- **Tempos (`GENRE_BPM`):** Ambient 60, Clásica 72, Neo-Soul 78, Gospel 84, Folk 92, Jazz 100, Pop 108 y Techno 114. No subir de ~118: el arpa y la celesta se atropellan.
- **Biomas (`scene_library.gd`):** `GENRES` da a cada género su título, criatura, paleta y orden. Nube, medusa, sol, llama y estrella vienen de las escenas propias; caracol (Clásica), gato (Jazz) y palomita (Pop) son nuevas. Un género que no esté en la tabla lleva una flor fija. Lee hasta 256 escenas.
- **Escenas propias:** siguen en el motor y en `ctest`, pero no se ofrecen. Brasas solo aparece si no hay ninguna otra. Sin importadas se ofrecen las armonías propias (ver «Publicación»).
- **Tira:** una tarjeta por bioma. Tocar la despierta salta a otra progresión suya en la siguiente frontera; tocar la que está en cola no hace nada; con otro bioma en cola, tocar la que suena lo retira. Al cambiar de progresión los colores no se mueven.
- **Sin repetir (`Biome.next_scene`):** suenan todas antes de volver a empezar, y nunca la misma dos veces seguidas. Una escena se gasta al sonar, no al pedirla. La última de cada bioma se guarda en `user://biomas.cfg`, para no empezar por ella otro día.
- **Bienvenida (`ui/welcome.gd`):** solo al abrir la app. El reloj espera parado; al elegir se pide la escena, que entra en el acto, y la música espera (Slice 9). Se puede pintar desde el mismo toque, mientras la criatura vuela a su sitio en la tira.
- **Tests:** grupo `biomas` del lienzo y `python tools/test_import_progressions.py`. Los tests usan su propia carpeta de escenas y su propia memoria (`memory_path`), nunca las del usuario, y arrancan sin bienvenida (`show_welcome`).
- **No tocar sin pedirlo:** las criaturas, las paletas, los tempos y la bienvenida están validados con la Wacom.

## Slice 9, completado («Lienzo y experiencia de uso»), aprobado como punto de control
El lienzo es un lugar, los trazos enseñan lo que suena y nada estorba al pintar.
- **Nivel por capa:** `EngineFeedback::layer_level` publica el pico reciente de cada capa, antes de la reverb; el puente lo da en `get_layer_levels()`. Solo mide: las huellas de audio no cambian. Tests: grupo `actividad` de `dsp_test` y `audio_bridge_check.gd`.
- **Fondos (`canvas_background.gd`, `shaders/backgrounds/`):** un shader por bioma con su `paint()`, más pétalos para los géneros sin criatura. Se calculan a media resolución y 36 veces por segundo; `background_mix` amplía, añade el grano y extiende el nuevo desde la tarjeta. Van en la capa -1, donde sí hay Bloom: no deben llegar a su umbral. Regla: 99 % de los píxeles por debajo de 0,25 de brillo; el grupo `fondos`, con ventana, lo mide en ocho momentos.
- **Trazo:** la presión va de un hilo a una pincelada ancha, con puntas afinadas y borde deshilachado. `Biome.matter` da la materia de cada bioma: borde difuso, aspereza, chispas y nitidez. Lo que solo varía a lo largo del trazo se calcula por vértice. El sonido no usa esta geometría.
- **Actividad (`audio_layer.gd`):** la capa que calla se atenúa y la que suena se enciende; arpa y celesta chispean al atacar. `FULL_LEVEL` compensa que cada instrumento tenga picos distintos. En pausa, a media luz.
- **Tira:** se pliega sola al aterrizar la criatura y al apoyar el lápiz en el lienzo. Su botón es la criatura activa.
- **Silencio inicial (`_waiting` en `main_canvas.gd`):** al elegir en la bienvenida, o al cambiar de bioma con el lienzo vacío, no suena nada hasta Play o el primer trazo. Un roce descartado vuelve a la espera; una pausa pedida por el usuario se respeta. En el beat 0 la capa se añade cuando el reloj ya se mueve: si no, el clarinete tarda hasta medio segundo en entrar.
- **Avisos (`ui/hint.gd`):** los textos están en `toolbar.gd`. Salen a los 0,5 s con el lápiz encima; nunca al pintar ni con el dedo. No usar `tooltip_text`.
- **Coste en el PC:** con 128 trazos y 11 remolinos, 1,2 ms de CPU y 2,6 ms de GPU por fotograma, más 0,3 ms del fondo. El trazo del Slice 8 gastaba 1,2 ms de GPU: vigilarlo en el hito móvil.

## Slice 10, completado («Cuaderno ilustrado»), probado con la Wacom
El fondo decide la piel: de día, papel y pigmento; de noche, la luz del Slice 9. Casi todo es Godot y `tools/`; en `dsp_core` y el puente solo se añade la nota pedal. Donde contradiga a los Slices 6c, 8 y 9 (tarjetas, bienvenida, fondos), vale esto. El boceto validado es `out/boceto_slice10.html` (sin versionar).
- **Fondos (`papers.gd`):** 5 de día (Niebla, Jardín, Colinas, Confeti y Papel, este con carta de 12 colores) y 6 de noche. Cada bioma propone el suyo y se puede poner cualquiera; la música no cambia. Ambient, Clásica, Folk y Pop van de día; Neo-Soul, Gospel, Jazz y Techno, de noche.
- **Dos hojas (`canvas_background.gd`):** la raíz pinta el papel, sin Bloom; `night_stage` es un `SubViewport` HDR con el Bloom, que solo trabaja si hay noche a la vista. Necesita `own_world_3d`: si no, su `Environment` tiñe también el papel. La transición es una mancha de agua (`reveal.gdshaderinc`).
- **Dos colores por papel musical:** `Biome.palette` (luz) e `ink` (pigmento).
- **Trazo en papel (`shaders/strokes/`):** carboncillo, acuarela, plumilla, lápiz y gouache, por ese orden de papeles. El grano se lee en coordenadas de la cinta, NUNCA con `TIME`: ya seca, la imagen no cambia. La música la templa y la hace respirar menos de un píxel; no le quita tinta.
- **Giros cerrados (`_rebuild_ink` en `musical_stroke.gd`):** la cinta de papel tiene su propia malla. El lado de dentro se queda en un pivote (`_pin`) y el de fuera gira en abanico. Un triángulo del revés pinta dos veces: lo vigila el grupo `papel`. `INK_PAD` y `_ink_edge()` repiten lo que calcula el shader; si cambia uno, cambian los dos.
- **Giros cerrados, de noche (`part()` en `stroke_deform.gdshader`):** la luz se suma, así que donde dos secciones seguidas se cruzan sale una rayita clara de lado a lado. Cada vértice conoce a sus dos vecinas (`_beside`) y llega solo hasta el cruce, también al empujar; el cuerpo no se estrecha. `_light_edges()` repite la cuenta en la CPU: si cambia una, cambian las dos. Lo vigila el grupo `papel`.
- **Presión:** el ancho es lineal y llega al máximo en `FULL_PRESSURE` (0,85); la carga, cuánto cubre, aparece desde el roce más leve. Las puntas son cortas a propósito: largas, tapaban la presión. No toca `stylus_input.gd` ni el sonido.
- **Paisaje mudo (`landscape.gd`, `land_shape.gd`):** hasta 64 formas (mancha, cielo, colina, hierba y silueta), siempre debajo de la música y sin una sola llamada al puente. Solo se repinta al cambiar algo.
- **Goma por trozos (`cut()` en `musical_stroke.gd`):** sustituye a la del Slice 7. Se lleva la rebanada que toca y el resto sigue con su sitio y su capa. Lo borrado es una marca por punto (`gone`); no se crean trazos nuevos. La presión decide cuánto abarca. La capa calla el tramo borrado (`phase_mask`, Slice 11) y se libera con el último trozo.
- **Goma y remolinos:** pasar por el núcleo o tocarlo los quita, y Deshacer los devuelve. Cuentan como música.
- **Nota pedal (`LayerGesture::held`):** un trazo largo (45 % del ancho), en el tercio de abajo y sin rizos es una sola nota grave que no se mueve en 4 vueltas de la progresión (`kHeldCycles`). La elige `pedal_score()`: la que mejor aguanta bajo todos los acordes. Las ventanas van con la escena, no con el trazo; con dos secciones, dura mientras no cambie la que suena (Slice 13). Arpa y celesta no sostienen: la repiten cada 8 beats. Un detalle que se une a la capa la pone en marcha, y al quitarlo vuelve a quedarse quieta. El robo de voces la deja para el final. Test: grupo `pedal` de `dsp_test`, que escribe `test_held_build_60s.wav`.
- **Goma y capas:** cada pasada borra solo la capa en la que se está (música o paisaje) o, si está vacía, la otra. Se decide al apoyarla. Limpiar vacía la capa en la que se está; otro toque, la otra. Deshacer las devuelve.
- **Ilustraciones (`godot/art/`):** salen de `python tools/bake_art.py` (Canvas 2D de Chrome sin ventana, fuentes en `tools/art/`). No se editan a mano. El ruido de los shaders es una textura horneada (`noise.gdshaderinc`); nada de `fbm` por píxel y fotograma.
- **Portada (`ui/welcome.gd`):** un paisaje del día a la noche con las ocho criaturas. Cada etiqueta se mide con el contorno real de su texto. Se vuelve a ella desde la tira; elegir allí empieza siempre otra obra (Slice 15b).
- **Barra e interfaz (`ui/paper_sheet.gd`):** hoja de papel de día y de noche; la tinta cambia de golpe a mitad de la transición para que siempre se lea.
- **Coste en el PC (1152 x 648, 128 trazos y 11 remolinos):** 1,4 ms de CPU por fotograma; en la GPU, 4,0 ms de noche y 2,3 ms en papel.
- **No tocar sin pedirlo:** el grosor máximo del trazo, la goma por trozos y las 4 vueltas de la nota pedal están validados con la Wacom.

## Slice 11, completado («Herramientas y color»), probado con la Wacom
La herramienta decide el papel y el color, sus notas; lo que la goma se lleva se calla. Donde contradiga a los Slices 4b, 5 y 7 (un color por instrumento, agrupar por color, velocidad 2x y 0,5x), vale esto.
- **Herramientas (`brushes.gd`):** Carbón/Tiza → cello; Acuarela/Spray → viola; Lápiz → clarinete; Gotas/Puntos → arpa, o celesta con un pigmento claro. La plumilla queda guardada, sin botón. En `MusicalStroke`, `role` (sonido), `medium` (dibujo) y `pigment` (color) son independientes, y `layer_id` no depende de cuántos dibujos tenga el trazo: una copia visual futura no abre otra capa.
- **Caja de acuarelas (`ui/paint_box.gd`):** 5 familias por 3 filas: luces arriba, cuerpo en medio y tierras abajo. Se abre desde la gota de la barra y se pliega al apoyar el lápiz. Cada herramienta recuerda su pigmento. `Palette.box()` saca los 15 de los cinco colores base de cada bioma, que no cambian; en las listas van por filas, de tierras a luces.
- **Color del paisaje:** la gota y la caja son las mismas, pero con los 15 colores mudos del fondo (`Paper.land`): oscuros, los del propio fondo y claros. Cada herramienta muda recuerda el suyo. Sustituye a las cuatro gotas del Slice 10.
- **Silencio:** altavoz en la portada y en la barra. `AudioDevice::set_muted` es un atómico con rampa de 30 ms tras el motor: el reloj, las capas y sus niveles siguen, así que el dibujo no se apaga. No se guarda entre sesiones.
- **Grupos de botones:** `set_pressed_no_signal` no desmarca a los demás; usar `_mark()` de `toolbar.gd`.
- **Criatura de la barra:** se centra por su dibujo (`MIDDLES` en `creature.gd`), no por su viñeta.
- **Iconos:** tras `bake_art.py bar` hay que reimportar con `--editor --quit-after 300`; si no, los nuevos no se ven.
- **Color → notas (`Tone` en `gesture.h`, `chord_colour.h`):** tierras, fundamental y quinta; cuerpo, la tríada; luces, tensiones, o la octava alta si no hay. Siempre del acorde vigente; el cello conserva el bajo real en cada cambio. El color propio de cada instrumento es el neutro.
- **Altura de la acuarela (`Voicing`):** tercio de arriba, la nota más aguda; centro, el acorde completo (4 voces, o 3 si hay varias capas así); abajo, la fundamental. Los demás conservan `register_shift`.
- **Longitud → motivo (`cycle_beats`):** 1 o 2 tiempos, 1 o 2 compases, o la frase entera (0). La figura se mantiene durante 32 beats y sus notas siguen al acorde. El lienzo ya no usa `time_scale`. La nota pedal no cambia y no tiene color ni motivo.
- **Máscara (`phase_mask`):** 32 tramos del recorrido de cada trazo, en el sentido en que se dibujó. La de la capa es la unión de las de sus trazos; a 0, la capa se libera. En un hueco no empieza nada, lo sostenido se suelta y lo pulsado muere solo; el reloj y las decisiones siguen. Al salir, lo sostenido entra en rampa (0,16 s) con el acorde de ese instante (`LayerBreath::resume`), también la pedal, que vuelve a su nota en cuanto encaja. Va por la cola (`AudioBridge.set_layer_mask`) y solo si cambia.
- **Ancla:** forma y color del primer trazo mandan en la capa. Mientras se dibuja, la capa suena neutra y entera.
- **Neutro:** con `LayerGesture{}` y la máscara entera, idéntico bit a bit al Slice 10.
- **Tests:** grupos `color`, `acorde`, `motivo`, `mascara`, `huecos`, `herramientas` y `slice11` de `dsp_test` (el último escribe el render) y `herramientas` del lienzo.
- **No tocar sin pedirlo:** las cuatro herramientas, las cajas de 15 colores (música y paisaje), los cortes de longitud del motivo y el silencio están validados con la Wacom.

## Slice 12, completado («Matices»), probado con la Wacom
Agua, Eco y Brisa se pintan encima de los trazos con un pincel (botón «Matices») y sustituyen a los remolinos. Empujar con el lápiz sigue igual.
- **Motor (`send_fx.h`):** tres buses globales con un envío por capa, suavizado por muestra (`SendSmoother`, que llega a 0 exacto para que el bus se duerma). Agua: *shimmer* de octava con paso-banda en el lazo y techo lento a la entrada, hacia la Reverb de siempre. Eco: 3/4 de beat, ping-pong; al cambiar el tempo funde dos lecturas (180 ms), nunca estira la cinta. Brisa: chorus lento.
- **A 0:** idéntico bit a bit al Slice 11. Una capa nueva nunca hereda envíos.
- **Puente:** `set_layer_sends(id, agua, eco, brisa)`, cada fotograma y por `std::atomic`.
- **Trazo (`shades` en `musical_stroke.gd`):** una lista por matiz con lo que lleva cada punto; no se modifica, se sustituye, y así Deshacer guarda solo la anterior. La presión pone el tope y repasar no suma. La capa toma el pico de sus trazos.
- **Dibujo (`stroke_shades.gd`):** la rejilla de alrededor la calcula `StrokeHalo` (C++, en la GDExtension, porque son miles de distancias por trazo). De noche, una sola pasada de luz (`aura.gdshader`); en papel, cerco de aguada, borde peinado y la propia cinta repetida tres veces. Todo viaja con el trazo al empujarlo.
- **De noche:** donde coinciden dos o tres matices, cada uno cede. La Brisa se abre a favor del viento y nunca cierra un contorno, que eso es el Eco. En papel, la Brisa no puede llevar pelillos sueltos.
- **Goma:** con Matices en la mano quita solo el matiz elegido y deja el trazo (`_shade_to` en `main_canvas.gd`). La goma normal se lleva el trozo con sus matices. Deshacer devuelve las dos cosas.
- **Costura (`brink` en `ink.gdshaderinc`):** en una vuelta cerrada los dos brazos se solapan a propósito y ahí se funden; si no, la acuarela sacaba una rayita. `FAR` y `SEAM` se repiten en el shader y en `musical_stroke.gd`. El pivote de un giro no respira.
- **Coste en el PC (128 trazos, 32 con los tres matices):** 0,3 ms de CPU por fotograma; en la GPU, 6,2 ms de noche y 4,0 ms en papel. Rehacer los matices de un trazo, 0,5 ms.
- **Tests:** grupos `agua`, `eco`, `brisa`, `matices` y `slice12` de `dsp_test` (el último escribe el render) y `matices` del lienzo.
- **No tocar sin pedirlo:** los tres matices y la goma selectiva están validados con la Wacom.

## Slice 12b, completado («Espejo»), probado con la Wacom
Un trazo con simetría se dibuja 2, 4, 6 u 8 veces, pero es un solo trazo, una sola capa y un solo Deshacer.
- **Copias (`mirror.gd`):** alrededor del centro de la ventana y siempre con reflejo; 6x y 8x son mandalas. La primera es el trazo tal cual. Son un grupo: deshacer cualquiera da otra de ellas, y así se sabe qué copia toca el lápiz. Se fijan al empezar el trazo; cambiar de simetría no toca lo pintado.
- **Sonido:** la capa se abre a los lados según lo que se separan las copias (`spread`, de 0,4 a 1; con 0, idéntico bit a bit al Slice 12). Mandan la apertura y el Eco del trazo que más lleve. 6x y 8x tienen un Eco mínimo (0,25), que no se ve ni se borra; si hay más Eco pintado, manda ese.
- **Voz espejo (`mirror_voice.h`), solo a 4x:** si la melodía sube, ella baja, siempre en una nota del acorde. Suena por debajo de la melodía y solo entra si hay una voz libre; es la primera que cede su sitio. No la llevan ni el cello ni la nota pedal. La decide el trazo ancla (`LayerGesture::mirror_voice`). Tiene su propio contador de azar.
- **Empuje (`field_group.gd`):** empujar una copia las mueve todas. Cerca de un eje, un empuje y su reflejo se oponen y la cinta se plegaría: se frena lo justo (`share`), y lejos de los ejes es 1. `MAX_FIELDS` se repite en `ribbon.gdshaderinc`; caben todas las simetrías en dos centros distintos.
- **Goma y matices:** desde cualquier copia, con el mismo efecto en todas y una sola `phase_mask`.
- **Límite:** además de los 128 trazos, 256 cintas contando copias (`MAX_RIBBONS`): 32 trazos a 8x.
- **Paisaje:** cada forma lleva sus copias en la misma máscara, y `landscape.gdshader` refleja también la aguada (`unfolded`). No suena. Las colinas se reflejan tal cual: a 4x o más también cuelgan de arriba.
- **Botón y guías:** un solo botón pasa por 2x, 4x, 6x, 8x y ninguna (también la tecla M). Los ejes se ven a lápiz o a tiza (`mirror_guides.gd`), solo mientras se va a pintar.
- **Papelera (`wipe()`):** se puede deshacer, igual que una pasada de goma. `clear()` lo suelta todo para siempre y solo la usan los tests.
- **Coste en el PC, empujando 32 trazos largos a 8x:** en la GPU, 9,8 ms de noche y 6,0 ms en papel; en la CPU, hasta 3,6 ms por fotograma. Vigilarlo en el hito móvil.
- **Tests:** grupos `espejo`, `reflejo` y `slice12b` de `dsp_test` (el último escribe el render) y `espejo` del lienzo; la papelera, en `goma`.
- **No tocar sin pedirlo:** las simetrías, su sonido y el empuje reflejado están validados con la Wacom.

## Slice 13, completado («Piezas A A B B»), probado con la Wacom
Una escena puede tener dos secciones, A y B, cada una con su progresión. Casi todas las importadas son ya piezas de 16 compases, en lugar de bucles de 4 u 8.
- **Armonía (`harmony_engine.h`):** hasta dos secciones de 48 acordes (16 hasta el Slice 17a), en un orden libre de hasta 8. `span_at(beat)` dice cuál suena y `next_change()`, cuándo entra otra distinta. Los beats se cuentan siempre desde que entra la escena.
- **Arreglador:** la A se escribe como si estuviera sola; la B, enlazada con el final y el principio de la A (`Scene::parts_b`). Cambian las notas, no el instrumento ni el registro.
- **Todo cuenta por sección, no por la pieza entera:** la máscara de la goma y los motivos empiezan de nuevo con cada una, y el clarinete cierra su frase antes de que entre la otra.
- **Nota pedal:** dura mientras no cambie la sección (en A A B B, las dos A seguidas) y la B tiene la suya: siempre otra y, entre las casi iguales, la más próxima a la de la A. Sin secciones, las 4 vueltas de siempre.
- **Archivo:** `.chroma-scene` admite `section A|B` y `form A A B B`. Con B y sin `form`, suena A A B B.
- **Importador:** `--library` busca en todo el pack una B del mismo género, modo y duración, distinta de la A, sin repetir acorde en las costuras y, si se puede, empezando en otro grado. Las progresiones de 4 compases van en A A B B y las de 8, en A B. El motor prueba cada pareja; si ninguna sirve, queda como bucle. En el lote actual de 64: 56 en A A B B, 6 en A B y 2 bucles.
- **Sin B:** idéntico bit a bit al Slice 12b.
- **Aviso del motor:** `EngineFeedback::scene_beat`, que solo mide. Se publica antes que `scene_tag`; hay que leerlos al revés, primero la etiqueta. El puente añade `form` a cada escena y `get_section()` (0 = A, 1 = B).
- **Lo que se ve:** en la B, el mismo fondo pasa a otra hora (`hour` en `canvas_background.gd`): luz de tarde de día (`AFTERNOON`) y de luna de noche (`MOONLIGHT`), en 1,4 s (`HOUR_TIME`). La criatura da un saltito en cada cambio de sección (`cheer()`). Los trazos no cambian. Sin letras, contador ni barra de progreso.
- **Tests:** grupos `secciones`, `costuras`, `suite` y `slice13` de `dsp_test` (el último escribe los dos renders); `escenas` y `fondos` del lienzo, y `audio_bridge_check.gd`. En el puente falso, la sección la pone el test. Lo que solo es cierto recién abierta la app se comprueba en `_check_start()`, antes que ningún grupo.
- **No tocar sin pedirlo:** la luz de la B y el saltito están validados con la Wacom.

## Slice 13b, completado («Sala y presencia»), aprobado de oído con A/B
Solo `dsp_core`: la orquesta suena en un sitio, más ancha, con ataques más vivos y un arco en las piezas A A B B. Cambió el sonido de todo lo anterior y, con él, las cinco huellas de `dsp_test`: donde un slice anterior diga «idéntico bit a bit», las de ahora son las del 13b.
- **Sala (`room.h`):** sustituye a la Freeverb y sigue siendo la única reverb. Primeras reflexiones de 10 a 60 ms, desde el sitio de cada capa, y cola FDN de 8 líneas (1,3 s; los agudos se van antes y los graves entran recortados). Los tiempos y signos de los rebotes salen de una búsqueda: no retocarlos a mano. La modulación es mínima a propósito: una nota sostenida se mueve menos de 1 cent.
- **Agua:** entra solo en la cola, con su nivel compensado (`kWaterToRoom`).
- **Anchura (`stage.h`):** todo lo que se añade va en Side (`L - R`), así que en mono desaparece y Mid no se toca. Cada instrumento tiene su sitio (`seat_of`). `StereoStage` quita los graves de Side por debajo de 140 Hz con un solo polo (con dos, los instrumentos graves se iban al centro) y, si Side pesa casi tanto como Mid, la baja despacio. Por eso un trazo en el borde ya no suena en un solo canal.
- **Seco sigue siendo mono:** con el envío de reverb a 0 no hay ni sala ni cuerpo.
- **Roces (`onset_grain.h`):** un grano de ruido filtrado de 20 a 75 ms por nota (arco, yema, macillo o lengua), que crece con la presión. Tiene final exacto y azar propio: después, la nota es idéntica bit a bit. En notas seguidas se reparte (`shared_touch`) para no juntarse en un siseo. No suena en las entradas en rampa.
- **Arco (`arc.h`):** depende solo del beat. A A B B: de -2,5 dB a 0, con el filtro y las reflexiones, y se recoge en los 6 últimos beats. Solo quita, nunca añade: la mezcla ya roza el limitador. Va aparte de la expresión de la capa, así que ni la agita ni cambia lo que decide tocar. Sin secciones no actúa.
- **Coste en el PC:** 36 ms de CPU por segundo con 5 capas (antes 29) y 78 con 12 (antes 71).
- **Tests:** grupos `sala`, `mono` (correlación, nivel y espectro al sumar), `ataque` y `arco`.
- **No tocar sin pedirlo:** la sala, la anchura, los roces y el arco están aprobados de oído.

## Slice 14a, completado («Equilibrio y exportar a `.wav`»), probado con la Wacom
Cada instrumento tiene su nivel y lo pintado se puede guardar como música, sin que el audio en vivo se entere.
- **Nivel (`LevelSmoother`):** va por instrumento, no por capa ni herramienta: arpa y celesta, aparte. Se aplica antes de repartir la señal a seco, sala y matices, así que a 0 no queda cola fantasma. Con 1 exacto, idéntico bit a bit al Slice 13b. El tope es `kMaxLevel` (1,35), que se repite en `balance_sheet.gd`.
- **Callado:** la capa sigue decidiendo sus notas, para volver al momento, pero sus voces son las primeras en ceder el sitio. Sus trazos quedan tenues (`show_volume` en `musical_stroke.gd`), y la luz y la acuarela bajan más que el resto (`DEEP_HUSH`), porque si no apenas se nota.
- **Hoja (`ui/balance_sheet.gd`):** botón «Equilibrio», junto al altavoz. Arrastrar una mancha la agranda o la encoge; un toque la devuelve a su anillo, e «Igualar», todas. Los niveles son de la obra: un lienzo nuevo empieza con todos en su sitio (Slice 15b).
- **Partitura (`offline_render.h`):** `OfflineRenderer` toca una `Score` (semilla, duración y eventos con su beat) con su propio `Engine`. Una foto del lienzo es una `Score` con todo en el beat 0. Los eventos en marcha entran en su muestra, también tras un cambio de tempo, y el resultado no depende del bloque.
- **Cierre:** `Engine::let_ring()` para el reloj; lo sostenido se suelta y lo pulsado resuena. Son 4 s de cola con un fundido en los últimos 150 ms, hasta el cero exacto.
- **Duración (`piece_beats`):** la pieza entera, desde su principio; los bucles se repiten hasta 16 compases. El mismo lienzo da los mismos bytes, pero no la misma improvisación que se oía.
- **Foto (`AudioDevice::snapshot`):** sale de lo que el hilo de control ya ha enviado, sin tocar el de audio. Respeta los niveles e ignora el altavoz en silencio.
- **Hilo (`mix_export.h`):** de baja prioridad. Escribe en `<archivo>.parte` y lo renombra al acabar; cancelar, fallar o cerrar la app lo borra.
- **Archivo (`wav_file.h`):** PCM de 24 bits a la frecuencia del motor, sin *dither*.
- **«Guardar»:** se apaga sin nada que se oiga y mientras se guarda. El diálogo es el del sistema (`choose_file` en `main_canvas.gd`, que los tests sustituyen); si no lo hay, va a la carpeta de música. El aviso final espera a que se levante el lápiz.
- **Coste en el PC:** 44 s de música con 5 instrumentos, en 1,6 s.
- **Tests:** grupos `niveles` y `exportar` de `dsp_test` (el último escribe el render), `audio_device_test`, `equilibrio` del lienzo y `audio_bridge_check.gd`, que exporta un archivo de verdad en una carpeta temporal.
- **No tocar sin pedirlo:** el tope de nivel, la hoja «Equilibrio», lo que se atenúan los trazos callados y el `.wav` exportado están validados con la Wacom.

## Slice 14b, completado («Línea de tiempo y vídeo»), probado con la Wacom
La pieza se vuelve a pintar sola, con su música, sobre una tira de papel que se recorre con el lápiz, y se guarda en `.mp4`. Decisiones, en `docs/HISTORY.md`.
- **Obra (`painting.gd`, `painting.tscn`):** trazos, capas, paisaje, fondo, goma, matices y Deshacer, fuera de `main_canvas.gd`, que se queda con el lápiz, la barra y las escenas. Puede haber dos a la vez: cada una duplica sus materiales.
- **Su tiempo:** en cada paso, `advance(delta)` y después `show_sound(delta)`. Nada de la obra usa `TIME`, `call_deferred` ni `Tween` por su cuenta: los shaders leen `seconds`, los fundidos avanzan en `animate()` y lo borrado se rehace en `tidy()`. Quien no sea el lienzo pone en `audio` algo que responda como el puente.
- **Cinta (`tape.gd`):** la obra graba en `tape` cada gesto con sus muestras y sus beats; `main_canvas.gd`, los niveles y las escenas. Deshacer retira la toma por el objeto que dejó en el historial. Un arrastre de Equilibrio es un solo cambio.
- **Repetición (`reel.gd`):** `tape.reel({id de escena: beats})` empieza en el último lienzo en blanco y quita los ratos muertos por compases enteros. `open(obra)` y, antes de cada paso, `play_to(obra, beat)`. Repetida a paso fijo da el mismo dibujo, dato a dato. `go_to()` va también hacia atrás: deshace con el historial de la obra y, si cae a medio gesto, lo empieza de nuevo.
- **Volver a ver (`replay.gd`), en tres pasadas de la misma cinta:** una obra a ciegas (`Pace.BLIND`) escribe la partitura, 10 ms por fotograma; otra (`Pace.STEPS`) es la que se ve, y la tercera es la del vídeo. Las dos últimas llevan por puente a `replay_audio.gd`, que contesta por dónde va la música y no hace caso de nada. La obra viva y la cinta duermen (`Painting.sleep`) y al salir siguen donde estaban.
- **Partitura (`ScoreBridge`, `ScoreRecorder`):** responde como `AudioBridge`, pero apunta. `advance(1/30)` por paso y `finish(beats)`. `beat_at`, `time_at` y `section_at` pasan de segundos a música.
- **Sonido (`ReplaySound` en `audio_device`):** toca la `Score` en memoria, en otro hilo, y el dispositivo la reproduce en lugar del motor, que se queda parado en su muestra. Lleva el reloj del dibujo. Saltar, parar y cambiar de pieza funden 8 ms. El altavoz la calla igual que al motor.
- **Tira (`ui/timeline_strip.gd`):** una mancha por gesto, con el color que tenga la obra en ese momento; goma, matices y papelera, como marcas tenues; la B, con su luz. Lo que aún no se ha pintado se adivina. Al arrastrar, el sonido salta cada 70 ms y calla con el lápiz quieto. Escape sale y Espacio la para. Barra y tira comparten los avisos (`ui/hinted_bar.gd`).
- **Guardar vídeo (`film.gd`):** 1920 px de lado largo a 30 fps, sin barra ni cursor. La obra va en un `SubViewport` HDR con `size_2d_override`; otro la pasa a sRGB con menos de un nivel de ruido, y se lee con `texture_get_data_async`, 4 fotogramas como mucho a la vez. Mientras guarda quita la sincronía vertical y luego la devuelve. Minimizada, `force_draw`. Cerrar la tira o la app lo cancela y borra el `.parte`. Sin Media Foundation solo se apaga ese botón.
- **Coste en el PC:** 37 s de pieza, guardados en unos 10 s y 38 MB (8 Mbps).
- **Vídeo (`video_writer/`):** `VideoWriter` es la interfaz por plataforma; `VideoExport`, el hilo que codifica, con una cola de 4 fotogramas que nunca pierde ninguno, y pone el sonido de una `Score` a 48 kHz. Fotogramas RGBA sRGB, con la fila de arriba primero y medidas pares. Escribe en `.parte`.
- **Media Foundation:** sus DLL van en carga diferida, para que la app abra en un Windows que no las traiga (`can_write_video()`). Sin fotogramas B: con ellos, la imagen se atrasa un fotograma del sonido.
- **Puente:** cada escena trae `bpm` y `beats`, y `get_variation_seed()` da la semilla.
- **Tests:** `partitura` de `dsp_test`, `audio_device_test` y `video_writer` en `ctest`; `cinta` y `repeticion` del lienzo; `audio_bridge_check.gd`; y `video_check.gd`, que con ventana y el puente real pinta, recorre y guarda `out/test_slice14b_video.mp4`. Un vídeo se comprueba con `video_writer_test ver <vídeo> <casillas.txt>`.
- **Ojo en los tests:** un array empaquetado dentro de otro `Array` va por referencia; para comparar dos momentos de una obra hay que copiarlo (`_look_of`).
- **No tocar sin pedirlo:** la tira de papel, el recorrido con el lápiz y su sonido, la vuelta al lienzo y el `.mp4` exportado están validados con la Wacom.

## Slice 15, completado («Guardar y abrir obras»), probado con la Wacom
Lo pintado se guarda solo y se vuelve a abrir desde un cuaderno, en la portada. La carpeta es `<Documentos>/Chroma Orchestra/obras`; en el móvil, la de la propia app (`WorkKeeper.default_folder()`). Los tests ponen siempre la suya en `works_folder` y sustituyen `Notebook.discard`: nunca la carpeta ni la papelera del usuario.
- **Archivo (`work_file.gd`, `.chroma-obra`):** bloques con su tamaño y su suma: cabecera, miniatura, escenas, estado final y cinta. Uno desconocido se salta; dañado o de un `FORMAT` posterior, no se abre y el lienzo no se toca.
- **Se abre por el estado final (`snapshot.gd`), nunca repitiendo la cinta:** repetir una obra larga cuesta 22 s en el PC; abrirla, 70 ms, y sus trazos van apareciendo en unos 0,7 s (`SEE_BUDGET`). La cinta queda para volver a verla. Deshacer empieza de cero.
- **Versiones:** en la cabecera van la del archivo, la del motor (`kSoundVersion`), la del dibujo (`DRAWING_VERSION`) y el procesador. Al cambiar una huella de `dsp_test` se sube la primera; al cambiar cómo un gesto da trazo, capa o notas, la segunda. No reordenar nunca `Tape.Kind`, `Brushes`, `LandShape.Tool` ni los fondos: están en los archivos. «Volver a ver» compara además lo repetido con el lienzo (`has_diverged`).
- **Escenas (`work.gd`):** dentro van los acordes en nuestro formato, sin el nombre ni el género del pack, y la clave del bioma (`Biome.key`). Siguen siendo derivados del pack: `*.chroma-obra` está en `.gitignore`.
- **Autoguardado (`work_keeper.gd`):** 1,5 s después de levantar el lápiz, y como mucho 20 s pintando. El hilo principal solo reúne referencias (menos de 2 ms); comprimir y escribir van en otro. En pausa y al cerrar se espera a que termine; al perder el foco, no. `SafeFile` (C++) escribe en `.parte` y sustituye de una vez.
- **Una obra por lienzo en blanco:** la papelera nunca toca la guardada, y Deshacerla vuelve a su archivo. Lo que deja la papelera no se guarda hasta pintar algo más, porque vaciar música y paisaje son dos toques.
- **Miniatura (`work_cover.gd`):** el mismo lienzo visto desde otra ventana, 640 px en WebP. Lo que no sea de la obra (cursor, guías) va en la capa de visibilidad 4.
- **A ciegas (`Pace.BLIND`):** ya no construye mallas; prepara «Volver a ver» de 4 a 5 veces antes.
- **Tests:** grupo `obras` del lienzo (con ventana, también la miniatura), `audio_bridge_check.gd` y `ctest`. La medida, `opening_cost.gd -- --work=larga`; con `--replay`, además, repitiendo la cinta.
- **Cuaderno (`ui/notebook.gd`):** la última obra en grande y las demás detrás, por fecha del archivo; solo se leen las de la hoja que se ve. Un toque la abre: su miniatura crece hasta tapar la pantalla, debajo se cambia el lienzo y se funde. Las dañadas no salen.
- **Arrancar:** mantener el lápiz la despega. Se puede volver a pegar hasta cerrar el cuaderno, y solo entonces se borra (`throw_away`): a la papelera del sistema o, en Android e iOS, que no tienen, directamente. Si la papelera falla en el escritorio, no se borra.
- **Botón:** en la esquina de la portada, con la última obra en la tapa; sin obras, no está. Es alto y estrecho para dejar aire a la C del título, también en 4:3 (lo vigila `portada`: 24 px como poco).
- **Portada:** ya no lleva el subtítulo «¿Con quién pintas hoy?», tampoco en `tools/art/`.
- **Guardado con prisa:** al cerrar o ir al cuaderno no hay tiempo para la miniatura; si la app sigue, se guarda otra vez con ella (`_view_late`).
- **Test de paneo, sin aclarar:** «Al dibujar, el paneo sigue al lapiz» falló una vez con ventana (acabó en 0,12 en vez de 0,58) y no se ha repetido. No es el ancho del viewport, porque el primer valor salía bien, ni un movimiento ajeno del ratón, que da otro fallo.

## Slice 15b, completado («Lienzo nuevo desde la portada»), probado con la Wacom
Solo Godot. Donde contradiga a los Slices 10 y 14a (volver con el dibujo a medias, niveles de la sesión), vale esto.
- **Lienzo nuevo (`_start_anew` en `main_canvas.gd`):** tocar una criatura en la portada, también la misma, empieza otra obra: en blanco, en silencio, sin nada que deshacer, con otra semilla, otra progresión, los niveles en su sitio y el pincel de la música en la mano. Herramienta, colores y simetría se recuerdan. La tira sigue cambiando de bioma sin tocar el dibujo.
- **La anterior:** ya está en el cuaderno. Si no se ha podido guardar (disco lleno), no se vacía: el dibujo sigue, en el bioma elegido.
- **Pasar página (`WorkKeeper.turn_over`):** obligatorio al vaciar la cinta. Sin ello, el autoguardado cree que la obra nueva sustituye a una deshecha y pisa el archivo anterior.
- **Etiquetas (`FEET` en `ui/welcome.gd`):** siempre debajo de su criatura y a la misma distancia (`TAG_GAP`), también al despertarse y crecer. Van en su propia capa, por delante de las colinas. `portada` vigila que ninguna toque a una criatura ni a otra etiqueta, tampoco en 4:3.
- **Con ventana:** en 2 de 9 pasadas de `portada` falló una comprobación de criaturas dormidas, cada vez una distinta. Sin ventana no ha pasado. Encaja con el ratón real sobre la ventana, pero no está demostrado.
- **Tests en silencio (`tests/quiet.gd`):** el puente de verdad sale siempre de ahí, callado desde antes de abrir el dispositivo; nunca crearlo a mano ni devolverle el sonido. `audio_bridge_check.gd` falla si algún test de la carpeta se lo salta. Vale también para los scripts de usar y tirar.
- **No tocar sin pedirlo:** el lienzo nuevo desde la portada y el sitio de las etiquetas están validados con la Wacom.

## Slice 16a, completado («Rehacer»), probado con la Wacom
Solo Godot. Primera tanda del Slice 16.
- **Pila (`undone` en `painting.gd`):** los mismos objetos del historial, con lo que hace falta para devolverlos. Un trazo o una forma va en una `Erasure`, así que vuelve por `_restore()`; las pasadas de goma y de matices guardan también cómo quedó cada trazo.
- **Mientras espera:** no suena ni ocupa capa; Deshacer la apaga en el motor (`remove_stroke`) si era su último trazo. Solo queda un nodo oculto.
- **Cuándo se vacía (`forget_undone`):** al entrar algo nuevo en el historial, siempre por `_remember()`, y al cambiar de obra. Libera nodos y máscaras. Un roce, la goma en vacío, empujar, los niveles, el fondo, el bioma y la simetría no la vacían. Las repeticiones no guardan nada para Rehacer.
- **Cinta:** la toma vuelve justo detrás de la que tenía delante, con sus beats. `_replace()` no toca los niveles ni fondos anteriores a un gesto deshecho, porque puede volver.
- **Papelera:** rehacerla guarda antes la obra, como al vaciar (`redo()` en `main_canvas.gd`).
- **Teclas:** Ctrl+Y y Ctrl+Mayús+Z.
- **Barra:** los botones miden 40 px y los separadores 9 para que quepa; en Paisaje ocupa 1117 px de 1152.
- **Tests:** grupo `rehacer`, que baja y sube por todo el historial comparando cada paso. `_start_blank()` deja el lienzo sin restos de otros grupos.

## Slice 16b, completado («Grosor base y Grafito»), probado con la Wacom
Solo Godot. Donde contradiga a los Slices 10 y 11 (cinco herramientas de paisaje, la goma se lleva formas enteras), vale esto.
- **Puntas (`Brushes.NIBS`):** fina, normal y gruesa. Son la parte del recorrido del material por la que se mueve la presión, y solo entran en `_measure()` de `musical_stroke.gd`. La normal es idéntica bit a bit a la de antes; la gruesa no pasa de su máximo.
- **No cambian lo que suena:** ni la carga (cuánto cubre) ni las órdenes al motor. La goma y los matices sí siguen el ancho que se ve.
- **Elegirla:** fila «punta» en la caja de acuarelas; la gota de la barra crece o encoge. Cada herramienta recuerda la suya.
- **Grafito (`graphite_line.gd`, `graphite.gdshader`):** el lápiz mudo, sexta herramienta de Paisaje. Hereda de `LandShape`, pero es una malla que se pinta directamente, sin máscara ni aguada. Las formas se crean con `Landscape.new_shape()`.
- **Su malla:** cuatro vértices por tramo, siempre en el mismo sitio; alargarla o cortarla rehace solo los que cambian. Dos tramos se juntan en la bisectriz sin pisarse: donde se pisan, se oscurece.
- **Su dibujo:** el grano es el del papel, en coordenadas del lienzo. Del pigmento queda un tinte: es plomo. Un toque deja un punto, con lo más que se haya apretado.
- **Goma por tramos:** una marca por punto (`gone`), y `line_cuts` en `Erasure` para Deshacer y Rehacer.
- **Qué se lleva una pasada por el paisaje (`_erase_land`):** lo primero que toque manda. Si hay Grafito a la vista en cualquier parte del círculo, solo recorta Grafito; si no, formas enteras. Una línea tapada por una colina o una silueta no cuenta ni se borra.
- **Límite:** 256 líneas (`MAX_LINES`), aparte de las 64 formas.
- **Archivo:** `FORMAT` 2, con `nib` y `gone`. En las de formato 1 toda punta es la normal; `DRAWING_VERSION` no cambia.
- **Barra:** en Paisaje se esconde «Al tocar», y mide 1116 px como mucho.
- **Repintado:** solo se pinta el fondo que se ve; el que se va, durante la transición. En el PC, borrando sin parar con 64 formas y 256 líneas: 3,2 ms de CPU por fotograma (7,3 el peor) y 2,8 de GPU.
- **La goma de los trazos no depende de los fotogramas:** el ancho junto a un corte se mide antes de cada toque (`_know_widths()` en `musical_stroke.gd`), no en `tidy()`, que solo rehace la malla. Las cintas grabadas antes pueden repetirse con algún corte un punto distinto: por eso `DRAWING_VERSION` es 2. Lo vigila `grosor`, con las tres puntas.
- **Tests:** grupos `grosor` y `grafito`; puntas y Grafito van también en la pieza de `cinta`, `obras` y `rehacer`.
- **No tocar sin pedirlo:** los anchos de las tres puntas, el tacto y el tinte del Grafito y la goma sobre el paisaje están validados con la Wacom.

## Slice 17a, completado («Piezas escritas»), aprobado de oído con A/B
Solo `dsp_core` y `tools/`: el preludio op. 28 n.º 4 de Chopin suena escrito, con la melodía nota a nota.
- **Archivo (`.chroma-piece`):** una escena con `tempo`, `meter`, `key` y sus notas (`note <papel> <beat> <beats> <midi> <velocidad>`). Lo lee `parse_scene()`, y el formato está en `scene_file.cpp`. Solo compases de cuatro negras. A diferencia de las escenas del pack, se versiona (`godot/pieces/`): solo música libre de derechos, con su procedencia en un comentario.
- **Importador:** `python tools/import_piece.py <midi> --out … --name … --key E:min --melody 1 --accompaniment 2 --sections 13,13 --sustain --source …`. Deduce los acordes del acompañamiento y nunca cambia una nota de altura: de las ajenas a su acorde solo avisa. Una que ni el cello alcance se quita solo si suena también una octava más arriba, y lo dice. Los matices salen de la velocidad y del CC7.
- **Cuerdas largas (`--sustain`, `sustain()`):** funde las corcheas repetidas del acompañamiento, que con arco sonaban a órgano o a acordeón. Entre acordes solo se mueve la voz que cambia; el arco se renueva en cada compás, y así crece la cuerda. Los silencios y los acordes largos se conservan. Si la viola pasa de 3 voces, pierde la octava doblada de arriba. Sin la opción, todas las notas quedan como en el MIDI.
- **Equilibrio:** la cuerda toca al 54 % de la fuerza del piano, con un techo de 32, y los acordes largos, al 65 %. Queda de 3 a 7 dB(A) por debajo del clarinete, también en el clímax; en los acordes finales manda ella. Lo vigila el grupo `pieza`.
- **Reparto:** clarinete, la melodía; cello, la voz grave (en *divisi* si la viola no baja); viola, el resto, a 2 o 3 voces.
- **De absolutas a relativas (`piece.cpp`, `relate_note()`):** exacto al semitono: nota del acorde, paso de su escala o paso más `alteration`. Las absolutas solo existen en el archivo y en el hilo de control. Lo que no cabe en su instrumento se rechaza; no se mueve de octava.
- **Papel escrito (`Scene::written`):** toca su parte sin respiración: ni la semilla ni el gesto la cambian. La goma sí la calla y, al salir del hueco, lo sostenido vuelve en rampa. Una capa que nace en un silencio espera. Los papeles sin parte (arpa y celesta) improvisan sobre los acordes. Con partes escritas no actúa el arco (`arc.h`).
- **Límites:** 256 notas por patrón y 48 acordes por sección (antes, 128 y 16); una `Scene` ocupa 111 KB y copiarla cuesta unos 5 µs. El cello baja hasta Si1 (antes, Do2).
- **Celesta:** si un acorde no le cabe a tres notas sin rozarse, toca una menos; antes se rechazaba la escena.
- **Sin partes escritas:** idéntico bit a bit; `kSoundVersion` no cambia.
- **Tests:** grupo `pieza` de `dsp_test` (escribe el render, solo con clarinete, viola y cello) y `python tools/test_import_piece.py`.
- **No tocar sin pedirlo:** el arreglo de `chopin_op28_4.chroma-piece` y su equilibrio están aprobados de oído.

## Slice 17b, completado («La gran ola»), aprobado como prueba de concepto
La ola de Hokusai, pintada por script a partir de las notas del 17a: una obra como otra cualquiera, con su cinta.
- **Tramos (`play <papel> <beat> <beats>`):** en un `.chroma-piece`, por sección y hasta 8. Un papel que improvisa y tiene alguno calla fuera de ellos; sin ninguno, improvisa siempre. Van en `Scene::cues` y solo se consultan en `follow_mask()`. `Engine::set_cues(papel, false)` ignora los de un papel, también en marcha: idéntico bit a bit a la pieza sin ellos. El importador los admite con `--play A:harp:28:11`.
- **Silencio inicial (`opening_beat()`):** parado, el reloj de una pieza espera en su primera nota (el beat 3), no en el 0. Se adelanta la posición, no el origen: los compases no se mueven y, en la segunda vuelta, el silencio sigue. Motor, `ScoreRecorder`, `OfflineRenderer`, `tape.gd` (`opening`) y `reel.gd` empiezan en el mismo beat.
- **Sin partitura ni tramos:** idéntico bit a bit; `kSoundVersion` y `DRAWING_VERSION` no cambian.
- **Puente:** las escenas que son piezas traen `written` (papeles) y `opening`; las demás no tienen esas claves. `get_scene_notes(id)` da las notas en orden y `start_score_export(partitura, ruta)`, el `.wav` de una repetición.
- **Una capa por papel escrito (`written` en `layer_pool.gd`):** el trazo se une a ella esté donde esté. Lo ponen `_follow_score()` en el lienzo vivo y `reel.gd`, que recibe las piezas en `tape.reel(beats, piezas)`.
- **Fuera de la tira:** al abrir una obra con partitura, la pieza viste a su bioma pero no se suma a sus progresiones (`load_scenes()`).
- **Pintor (`score_painter.gd`):** de notas y curvas guía a gestos de un solo lápiz. La altura ondula la guía y la velocidad da la presión. Sin azar: mismas notas, mismos gestos.
- **Cuadro (`great_wave.gd`):** guías, colores, orden y niveles: 71 trazos, 19 formas y 5 capas, del beat 3 al 88. Un gesto posterior al 88 haría que la repetición durase dos vueltas.
- **Hacerlo (`tests/great_wave_make.gd -- --out=<carpeta>`), en dos pasadas:** con `--headless`, la obra y el `.wav` (7 s); después, con ventana, la miniatura y el `.mp4` (40 s). Con ventana y `--look`, solo capturas. La de `out/` no se versiona; `--install` deja la buena en `godot/works/` (Slice 17c).
- **Tests:** grupo `pieza` de `dsp_test`, `audio_bridge_check.gd`, y `pieza` y `ola` del lienzo.

## Slice 17c, completado («La gran ola» en el cuaderno), probado con la Wacom
Solo Godot. Donde contradiga al Slice 15 (sin obras, el botón del cuaderno no está), vale esto.
- **Retoques del cuadro:** los remeros son toques sueltos de Grafito y cada garra, un trazo de lápiz; ninguno mide lo mismo (`UNEVEN`). La celesta baja de 0,6 a 0,48 en su segunda entrada (`LATER`), con un cambio de nivel que queda en la cinta (`ScorePainter.levels`).
- **Obras de la app (`Notebook.CLASSICS`, `godot/works/`):** en la última hoja del cuaderno, detrás de las propias, con cantoneras y su título y autor en lugar del día (`title` y `author` en la cabecera). Mantener el lápiz no las despega. Se versionan: solo pueden llevar música libre de derechos.
- **Botón del cuaderno:** está siempre; sin obras propias, con la ola en la tapa.
- **Al abrirla (`_admire` en `main_canvas.gd`):** se ve terminada 0,9 s y empieza «Volver a ver». Si antes se apoya el lápiz o se da a Play, se queda en el lienzo. Al cerrar la tira queda el cuadro terminado, en silencio.
- **Copia (`WorkKeeper.follow`):** una ruta `res://` no se escribe nunca. Lo primero que se pinte, borre o matice encima empieza otro archivo; empujarla o cambiarle el fondo o los niveles, no (`_lent`).
- **Si cambia el cuadro, `kSoundVersion` o `DRAWING_VERSION`:** hay que rehacerla con las dos pasadas de `great_wave_make.gd` e `--install`. El grupo `ola` avisa si no es la que sale del código, y `cuaderno`, si es de otra versión del dibujo.
- **Orden del paisaje (`_due` en `landscape.gd`):** una forma recién añadida se pinta un fotograma después. En el mismo salía debajo de las anteriores hasta el siguiente repintado; pasaba también con las hechas a mano. Lo vigila `paisaje`, con ventana.
- **Al exportar la app:** `*.chroma-obra` y `*.chroma-piece` tienen que ir en el filtro de archivos incluidos; Godot no los toma por recursos.
- **Tests:** `cuaderno`, `ola` y `paisaje`.
- **No tocar sin pedirlo:** las garras, los remeros, el sonido de la ola, la hoja protegida y la copia están validados con la Wacom.

## Slice 17d, completado («Gotas que suenan al momento»), probado con la Wacom
En una pieza con tramos (`play`), pintar a mano con arpa o celesta suelta a ese instrumento: deja de callar fuera de ellos.
- **La marca (`is_free` en `musical_stroke.gd`, `free` en la cinta y en el archivo):** la pone solo `main_canvas.gd`, si el papel del trazo está en `cued` (`get_scenes()`). Los trazos de la propia obra no la llevan.
- **Lo demás se deduce (`_send_cues()` en `painting.gd`):** mientras quede vivo un trazo marcado, aunque sea un trozo, el papel entero no espera a sus tramos, tampoco en las gotas de la obra; el otro instrumento no cambia. Goma, papelera, Deshacer y Rehacer no guardan nada aparte.
- **Orden:** `set_role_cues(papel, activos)` va antes que la capa, para que nazca sonando.
- **Coherencia:** `ScoreEvent::SetCues` en la partitura (Volver a ver y vídeo, desde que se pintó el trazo) y en la foto (`.wav`, desde el principio).
- **Sin marca:** todo como antes. `FORMAT`, `DRAWING_VERSION` y `kSoundVersion` no cambian, y la ola no se rehace.
- **Tests:** `pieza` de `dsp_test`, `audio_device_test`, `audio_bridge_check.gd`, y `pieza` y `cuaderno` del lienzo.
- **No tocar sin pedirlo:** el desbloqueo por instrumento está validado con la Wacom.

## Slice 18, completado («Obras en ventanas de otro tamaño»), probado con la Wacom
Solo Godot. La obra tiene su propio tamaño y se ve entera y centrada en cualquier ventana. No cambian `FORMAT`, `DRAWING_VERSION` ni `kSoundVersion`.
- **Dos medidas (`painting.gd`):** `canvas`, el tamaño de la obra, lo fija el primer gesto; `view` es lo que se ve, en unidades de la obra y con los márgenes. Todo lo que se pinta, graba y guarda va en unidades de la obra: nada debe usar `get_viewport_rect()` para situar un dibujo. En blanco y sin nada que deshacer ni rehacer, `canvas` sigue a la ventana.
- **Encaje (`fit()`):** un `canvas_transform` por `Viewport`, que no toca los `CanvasLayer`. En la ventana en la que nació es la identidad exacta. `main_canvas.gd` convierte con `from_window()`; `stylus_input.gd` no se entera.
- **Márgenes (`room`):** también se pinta en ellos. Cada trazo o forma guarda cuánto se sale de lo que se veía, y al abrir la obra en otra ventana se deja ese sitio, igual a ambos lados. Si se deshace o se borra entero, desaparece. Es opcional en el archivo. Con el lápiz apoyado no se reencaja; al redimensionar, sí.
- **Repetición y vídeo (`frame()`):** no deciden su tamaño; toman el del lienzo vivo. El vídeo y la miniatura conservan la forma de `canvas`, con los márgenes dentro.
- **Miniatura (`work_cover.gd`):** si el fondo del lienzo no llega a todo lo que se ve en ella, monta el suyo durante unos fotogramas (`be_like()`).
- **Colinas (`_spread_skirt` en `land_shape.gd`):** un faldón, siempre el mismo y solo fuera de `canvas`, las lleva hasta el borde de la ventana. La vista solo recorta (`area(view)`), nunca cambia la geometría.
- **Capas:** `Replay/Screen` va en la 1 y `UI` en la 2.
- **La barra no se adapta:** en ventanas de menos de unos 1120 px de ancho se sale por los lados, igual que antes.
- **Tests:** grupo `ventana`; con ventana mide además que se vea lo mismo a otros tamaños y que la miniatura no tenga huecos.
- **No tocar sin pedirlo:** el encaje en la ventana, pintar en los márgenes y las colinas hasta el borde están validados con la Wacom.

## Slice 19a, completado («Trazos de arco», solo `dsp_core`), aprobado de oído
El lápiz frota la cuerda: suena mientras se dibuja, calla al levantarlo y vuelve en su beat. El puente, la cinta, la exportación y el lienzo son el 19b. En el código se llama *bow*, porque `arc.h` ya es el arco de las piezas A A B B.
- **Gesto (`BowStroke` en `bow.h`):** hasta 128 puntos `(beat, altura, presión, paneo)`, con su sección, su beat, su color y su `phase_mask`. `add()` descarta el punto que menos se echa en falta. Un trazo es una voz y guarda la altura, nunca la nota.
- **Notas (`bow_note()`):** la altura elige la nota y el color, entre cuáles: tierras, fundamental y quinta; cuerpo, la tríada; luces, el acorde con sus tensiones y, en las tríadas, también la 7.ª y la 9.ª de la escala (nunca la 9.ª menor). Se resuelve con el acorde que suena, ligado y sin glissando. Para que no tiemble, hay un margen entre notas (`kBowStickiness`) y 30 ms de permanencia (`kBowDwellSeconds`).
- **Voz (`bow_voice.h`):** la presión sostiene y abre el timbre: nivel, brillo, resina, vibrato y lo que tarda en hablar. El mordiente sale de lo deprisa que se aprieta, también a mitad de nota; la velocidad del lápiz no entra. A presión 0, el arco está separado. `kEven` iguala las notas que realza la caja.
- **Una capa por papel (`LayerConfig::bowed`, `bow_layer()`):** la comparten todos sus trazos, con 6 a la vez como mucho; uno más suelta al más antiguo. Al apilarse, cada uno cede un poco (`kStackPower`). Hay 64 sitios entre todas las capas. Cada trazo tiene su paneo: en estas capas no cuentan `pan` ni `spread`. No respiran ni adoptan la parte de la escena.
- **Motor:** `lower_bow()`, `lift_bow()` y `bow_hand()` (`std::atomic`) para el lápiz en vivo; `set_bow()` y `clear_bow()` para lo grabado. Hay una sola mano. En vivo suena también en pausa y no se roba nunca. Lo recién tocado no se repite hasta la vuelta siguiente; un trazo que se incorpora a mitad entra en rampa.
- **Solo cello (`can_bow()`):** la viola llega en el Slice 21a y el clarinete, soplado, en el 21c.
- **Sin capas de arco:** idéntico bit a bit; `kSoundVersion` no cambia.
- **Coste en el PC:** 28 ms de CPU por segundo con 6 trazos a la vez.
- **Tests:** grupos `frotar`, `arcos` y `slice19a` de `dsp_test` (el último escribe el render).
- **No tocar sin pedirlo:** el timbre está aprobado de oído y con la Wacom, también el del registro medio-agudo a solas.

## Slice 19b, completado («Trazos de arco en el lienzo»), probado con la Wacom
Dos reglas fijas: el gesto se graba a 30 Hz, nunca por fotograma, y un arco pintado en pausa queda en el beat en el que está parado el reloj.

**Paso 1, motor y puente, hecho.**
- **Capa y sitios:** `add_bow_layer(capa, papel)` y 64 sitios, que elige quien llama. Quitar la capa los libera.
- **A mano:** `lower_bow()`, `move_bow()` (por `std::atomic`) y `lift_bow()`. Después, `set_bow()` deja el gesto en su beat.
- **Medir (`BowTake`, `bow_take.h`):** un punto cada 1/30 s, más el de apoyar y el de levantar, e interpola entre muestras del lápiz. Cada punto son 5 números: beat, altura, presión, paneo y sitio en la pincelada. Se mide una sola vez.
- **Ataque:** grabado a 30 Hz muerde como en vivo (0,2 dB menos), así que la rejilla no se afina. Un acento muy brusco a mitad de nota pierde hasta 1,8 dB si cae entre dos puntos.
- **En pausa:** lo recién pintado no lleva la marca de «ya ha sonado»; lo decide `Engine::set_bow()`, no el puente.
- **Goma:** `set_bow_mask()` no corta la nota; con 0, libera el sitio.
- **Cola:** 256 órdenes, y los gestos en 80 slots fijos.
- **Partitura:** `ScoreRecorder` escribe un `DrawBow` cuando llega el gesto, con el beat en el que se apoyó; `OfflineRenderer` mueve la mano en la rejilla del motor. Un arco descartado no se escribe. La foto lleva un `SetBow` por arco.
- **Dónde suena:** `get_section_place()` da `{section, beat}` de una vez, y `section_place_at(segundos)`, en la partitura.
- **Sin arcos:** idéntico bit a bit; `kSoundVersion` no cambia.
- **Tests:** grupo `mano` de `dsp_test`, `audio_device_test` y `audio_bridge_check.gd`.

**Paso 2, lienzo y obra, hecho y probado con la Wacom.** Solo Godot.
- **Elegirlo:** fila «toque» (bucle o arco) en la caja de la gota, solo con Carbón/Tiza, que lo recuerda (`Brushes.Touch`). En `MusicalStroke`, `is_bowed`.
- **Medirlo (`bow.gd`, `Hand`):** con el tiempo de `Painting.advance()`, no el del reloj de música. Con el lápiz quieto, la obra repite la última muestra cada 1/30 s, también en la cinta.
- **Un solo dato:** `{section, beat, points}` va igual en el trazo, en su toma y en el archivo; una repetición lo recibe hecho y no lo mide.
- **Toque quieto:** más de 0,25 s (`QUIET_TIME`) deja una mancha de cinco puntos con la presión más alta.
- **Capa (`bow_layer()` en `layer_pool.gd`):** una para todos, con los valores de reposo aprobados en el 19a (`BOW_*` en `role_sound.gd`), sin acento ni presencia. Los 64 sitios los reparte `Painting.bows`.
- **Simetría:** una voz centrada. 6x y 8x no llevan aquí su Eco mínimo: mojaría todos los arcos.
- **Goma:** `Bow.mask()` pasa de lo borrado a los instantes en los que el lápiz estuvo ahí, y va con `set_bow_mask()`.
- **Dibujo:** `comb()` en `ribbon.gdshaderinc`, que comparten la luz (`bristles`) y la tinta (`kind` 5).
- **Archivo:** `FORMAT` 3 solo si algún trazo o alguna toma lleva arco; si no, `PLAIN` (2).
- **Tests:** grupo `arco`, con ventana también el dibujo, y `_check_painted_bow()` en `audio_bridge_check.gd`. `pen_check.gd` se usa a mano: con la Wacom, Godot avisa de la presión unas 130 veces por segundo aunque el lápiz no se mueva.

**Paso 3, la vuelta y el tacto, hecho y probado con la Wacom.** La vuelta es de Godot y del puente; la curva, de `dsp_core`.
- **Curva de presión (`weight()` en `bow_voice.h`):** del lápiz al arco, a la entrada de la voz, para que el fuerte se guarde para el final. Con el lápiz a la mitad quedan unos 10 dB(A) por subir (antes, 6 o 7) y a tres cuartos, 4 (antes, menos de 3). El fuerte no se mueve; lo flojo suena algo más flojo (a un cuarto, unos 5 dB menos). Volumen, timbre y mordida van juntos, y vale igual en directo que grabado: el gesto guarda la presión del lápiz, así que el dibujo no cambia, y los arcos ya pintados suenan también con ella. `kSoundVersion` no cambia. Lo vigila `frotar`.
- **Qué se ve:** el arco que suena se recorre solo por donde fue el lápiz, con su presión. De noche, un hilo de luz; en papel, la tinta se moja y se seca detrás. Los demás arcos quedan apagados: su actividad es suya, no de la capa.
- **De dónde sale (`_follow_bows()` en `painting.gd`):** solo del sitio de la pieza en ese instante, sin memoria de los anteriores. Por eso vale igual en directo, hacia atrás en la tira y en el vídeo.
- **Lo que hace el motor, también aquí:** lo recién tocado espera a la vuelta siguiente (`bow_up`), lo pintado en pausa no, y de más de 6 a la vez se apaga el más antiguo (`Bow.let_go()`).
- **Goma:** en un tramo borrado el lápiz no aprieta (`Bow.is_open()`) y no hay cinta que encender.
- **Rastro:** se apaga por tiempo, en beats, no por distancia: el shader conoce cuatro sitios del lápiz (`trail`). `LIGHT_AGES` e `INK_AGES` se repiten en `bow.gd` y en los shaders.
- **Al secarse,** el papel queda idéntico: el agua solo añade, y su grano no depende del tiempo.
- **Coste en el PC:** seis arcos recorriéndose, menos de 0,1 ms de GPU.
- **Tests:** grupo `vuelta`, con ventana también el dibujo, `audio_bridge_check.gd` y `video_check.gd`, cuya pieza lleva un arco.
- **No tocar sin pedirlo:** la vuelta, el contraste de la tinta húmeda y la curva de presión están validados con la Wacom.

## Slice 19c, completado («Bucle de los arcos y orden del paisaje»), aprobado de oído y probado con la Wacom

### Bucle de los arcos
Los arcos vuelven cada 1, 2 o 4 compases; las gotas sueltas, cada 4 como poco (Slice 20b). Donde contradiga al 19a, 19b o 20a (vuelven con su sección, solo en la suya), vale esto.
- **Ciclo (`BowCycle` en `bow.h`):** el menor de 4, 8, 16… beats en el que cabe el gesto, en A y en B, en el punto del compás en el que se tocó. Un arco puede pasarse 0,25 beats (`kBowOverrun`) y esa cola se suelta; las gotas, nada. La rejilla empieza con cada vuelta de la pieza o, si el ciclo no cabe, cada varias.
- **La misma cuenta en Godot (`Bow.since_start()`):** si cambia una, cambian las dos. `get_section_place()` da `{section, beat, piece}`; `piece` es `[beats de la escena, lo que dura la pieza, dónde empieza la A, dónde la B]` y sustituye a `passes`.
- **`beat` cuenta desde la primera vez que empezó su sección** y puede pasar de lo que dura: así un gesto de más de 4 compases vuelve donde se tocó, también si fue en la segunda A. `FORMAT` no cambia.
- **Lo tocado a mano (`lifted`):** calla solo su vuelta, que cuenta hasta que pasa un ciclo entero desde que se apoyó. `_passes_of()` en `painting.gd` hace lo mismo.
- **La vuelta:** el shader conoce dos (`trail` y `trail_before`); la anterior sigue secándose mientras empieza la siguiente. `passing.w` son los beats que hace que acabó.
- **Sin arcos:** idéntico bit a bit; `kSoundVersion` y `DRAWING_VERSION` no cambian.
- **Coste en el PC:** 64 arcos, 0,8 ms de CPU por fotograma.
- **En los tests,** los renders del 19a y del 20a tocan cada trazo una sola vez (`play_once`).
- **Tests:** `arcos`, `mano`, `pulso` y `slice19c` de `dsp_test` (el último escribe el render), `vuelta` del lienzo, `audio_bridge_check.gd` y `video_check.gd`.
- **No tocar sin pedirlo:** el bucle de los arcos y cómo se seca una vuelta mientras empieza la siguiente están validados con la Wacom.

### Orden del paisaje
Solo Godot. El cielo y las colinas quedan detrás, se pinten cuando se pinten. Donde contradiga a los Slices 10 y 16b (cada forma, encima de las anteriores), vale esto.
- **Orden (`DEPTHS` en `land_shape.gd`):** fondo, cielo, colinas y, por orden de creación, mancha, hierba, silueta y Grafito; encima, los trazos. La forma entra ya en su sitio de `Landscape.shapes`, detrás de la primera que tenga que quedar delante, y de esa lista salen la miniatura, «Volver a ver» y el vídeo.
- **La marca (`sorted`, en la toma):** la pone solo `main_canvas.gd`. Sin ella, `begin_shape()` deja la forma encima de todo: así se repiten las obras de antes y se pinta «La gran ola», con su bruma sobre el Fuji. Lo nuevo que se pinte en una de ellas se coloca sin mover lo que había. `FORMAT` y `DRAWING_VERSION` no cambian, y la ola no se rehace.
- **Mientras se dibuja (`_is_among()` en `landscape.gd`):** si tiene otras delante, la forma en curso va entre ellas, con la máscara en vivo, y se repinta el paisaje entero cada vez que crece. Si va delante de todas, como siempre: sola y aparte.
- **Coste en el PC:** dibujar una colina detrás de 63 formas y 256 líneas, 0,9 ms de GPU por fotograma (2,4 el peor); delante, 0,2. La CPU no cambia. Se mide con `--only=coste`.
- **Tests:** `paisaje` (con ventana, también la forma en curso) y `ola`; la pieza de `cinta`, `obras`, `repeticion` y `rehacer` lleva una colina pintada al final.
- **No tocar sin pedirlo:** el orden y cómo se ve la forma en curso están validados con la Wacom.

## Slice 20a, completado («Pulsar»: motor y puente), aprobado de oído y probado con la Wacom
El lápiz pulsa cuerdas de arpa o celesta: cada toque es una nota y, al arrastrar, suena cada una que cruza. El lienzo es el 20b, y verlas volver, el 20c. En el código, *pluck*.
- **La cuenta (`pluck.h`):** qué cuerda suena, cuándo y con qué fuerza lo decide solo `PluckHand`, a pasos de tiempo. La siguen el lápiz en vivo, lo grabado (`PluckRun`, cada 1 ms) y quien dibuje las gotas (`list_plucks()`). No repetirla en Godot.
- **Capa (`pluck_layer()`):** es una capa `bowed` con arpa o celesta (`plucks()`), así que valen las órdenes, la cola, la máscara y la partitura de los arcos. Un toque es un gesto de un solo punto. `bow_layer(2)` sigue sin existir.
- **Sitios:** `kMaxBowStrokes` es 128, compartidos con los arcos, y la cola del dispositivo, de 512.
- **Tacto (`PluckFeel`):** 20 ms de espera a la fuerza, 12 ms entre cuerdas, 60 ms para repetir la misma, 100 ms de retraso como mucho, curva 0,6 y ajuste al pulso de 0,75. Los valores buenos son los de por defecto; `set_pluck_feel()` solo sirve para ajustarlos y no llega a la partitura ni al `.wav`.
- **Fuerza al grabar:** `BowTake.begin(…, strike)` deja en el primer punto lo más que se apretó durante la espera, que es lo que sonó.
- **Acordes:** la nota es la del acorde de 0,125 beats más tarde (`kPluckAhead`). Si uno nuevo entra a mitad de un barrido, la cuerda que queda delante suena al pasar por ella (`owed_`). La que ya no es del acorde se apaga con suavidad.
- **Barridos:** cada nota cede según lo que ya resuena en su capa (`kPluckStackPower`); sin ello llegaban al limitador.
- **Pulso:** `settle_pluck()` lo aplica quien graba, y solo con la música en marcha.
- **Puente:** `add_pluck_layer`, `settle_pluck`, `list_plucks` (beat, sitio en la pincelada, fuerza y nota), `get_pluck_feel` y `set_pluck_feel`; la partitura solo tiene la primera.
- **Escena de prueba (`pluck_smoke_test.tscn`):** arpa y celesta con mandos para el tacto, aparte del lienzo y con sonido.
- **Sin gotas sueltas:** idéntico bit a bit; `kSoundVersion` no cambia.
- **Coste en el PC:** con las 12 capas llenas, de 70 a 100 ms de CPU por segundo, con o sin 128 gotas; el peor bloque de 10,7 ms, 1,4 ms.
- **Tests:** grupos `pulsar`, `pulso` y `slice20a` de `dsp_test` (el último escribe el render), `audio_device_test` y `_check_plucks()` en `audio_bridge_check.gd`.

## Slice 19d, completado («Apagar y encender trazos»), probado con la Wacom
Un toque corto en Deformar apaga un trazo, o lo enciende, sin borrarlo. Donde contradiga al 17d (un trazo libre suelta a su instrumento mientras exista), vale esto.

**Paso 1, motor y puente, hecho.**
- **Marca aparte (`muted`):** en `LayerConfig` y en `BowStroke`; nunca es una `phase_mask` a 0, que libera la capa o el sitio. No toca lo borrado, el reloj ni las decisiones de la capa.
- **Capa entera (`Engine::set_layer_muted`):** se cierra en `follow_mask()`, como en un hueco. Al encenderla, lo sostenido vuelve en rampa y, si descansaba, suena en el acto: no hace falta `touch_layer`. La celesta puede tardar hasta 0,35 s si su nota siguiente ya está cerca.
- **Arco o gota (`set_bow_muted`):** el arco suelta la cuerda y, encendido a mitad del gesto, entra en rampa; lo ya pulsado resuena hasta el final. No repite lo que se acaba de tocar a mano.
- **Puentes:** `set_layer_muted(capa, apagada)` y `set_bow_muted(sitio, apagado)`, en el vivo y en la partitura. `add_stroke(…, muted)` y `set_bow(…, muted)`, opcional y al final, para lo que nace apagado: así no se cuela un ataque.
- **Partitura y foto:** `ScoreEvent::SetMuted` y `SetBowMuted`; la foto lo lleva en cada capa y en cada gesto.
- **Sin nada apagado:** idéntico bit a bit; `kSoundVersion` no cambia.
- **Tests:** grupo `apagar` de `dsp_test`, `audio_device_test` y `_check_muting()` en `audio_bridge_check.gd`.

**Paso 2, lienzo y obra, hecho.** Solo Godot.
- **El toque (`Tap` en `main_canvas.gd`):** menos de 0,25 s y de 8 px, con el botón Deformar, con Espacio o con el clic derecho o lateral. Un lateral con la punta apoyada cuenta una sola vez. Más largo o movido, empuja como siempre. Lo que se empujó durante el toque no queda en la cinta (`drop_push()`).
- **A cuál (`stroke_at()`):** el de encima de los que se ven ahí o, si no hay ninguno, el más próximo a menos de 12 px. Vale cualquier copia; lo borrado, no.
- **La marca es del trazo (`muted` en `musical_stroke.gd`), nunca de la capa.** `mute()` la pone a todos los de una capa de bucles; los arcos, de uno en uno. La capa solo calla en el motor sin ninguno encendido (`AudioLayer.is_muted()`), y conserva su sitio entre las 12.
- **Quién cuenta (`_heard()` en `audio_layer.gd`):** los encendidos o, si no hay ninguno, todos: así la máscara nunca es 0 por estar apagados. Registro, motivo y color siguen siendo los del ancla.
- **Orden (`_send_muted()`):** se apaga antes de cambiar nada más de la capa y se enciende después de su forma y su máscara. Lo que vuelve apagado (abrir, Deshacer, Rehacer) nace así.
- **Un trazo nuevo encima no hereda el silencio:** se une a la capa, la despierta y los demás siguen apagados. Con las 12 ocupadas entra en la más cercana de su papel, aunque esté apagada. Un arco que no cabe no entra, y parpadea el contador.
- **Trazo libre (17d) apagado:** deja de soltar a su instrumento, que vuelve a sus tramos; encendido, lo suelta otra vez.
- **Aspecto:** `GHOST` en `musical_stroke.gd`, sin actividad, chispas ni vuelta, también en pausa.
- **Historial y cinta:** `Muting` y `Tape.Kind.MUTE`, que guarda el sitio del trazo en `strokes` y cómo queda. En la tira, un punto pequeño. Apagar algo en una obra de la app empieza su copia.
- **«Guardar»** se apaga si no queda nada encendido.
- **Archivo:** `FORMAT` 4 si hay algo apagado, también si solo queda en la cinta; `BOWED` (3) con arcos y `PLAIN` (2) sin nada de eso. `DRAWING_VERSION` no cambia y la ola no se rehace.
- **Tests:** grupo `apagar`, con ventana también el dibujo; la pieza de `cinta`, `obras`, `repeticion`, `rehacer` y `ventana` lleva trazos apagados; y `_check_painted_muting()` en `audio_bridge_check.gd`.
- **No tocar sin pedirlo:** el toque corto, también con el botón lateral, y el aspecto fantasma están validados con la Wacom.

## Slice 20b, completado («Gotas sueltas en el lienzo»), probado con la Wacom
Casi todo es Godot; en `dsp_core` solo cambia el ciclo. Un toque o un barrido entero es un trazo, un sitio del motor y un Deshacer. Donde contradiga al 20c (hilo, dibujo, goma), vale el 20c.
- **Ciclo de 4 compases:** `kPluckCycle` (`bow.h`) y `PLUCK_CYCLE` (`bow.gd`), 16 beats como poco; si cambia uno, cambian los dos. La rejilla cruza de A a B, así que las notas se adaptan al acorde que toque. Los arcos no cambian.
- **Elegirlo:** fila «toque» en la caja de la gota, con Gotas/Puntos: bucle o suelto (`Brushes.Touch.PLUCK`). Cada herramienta recuerda el suyo (`_touches`).
- **Qué trazo es:** `is_bowed` vale para arcos y sueltas; `is_plucked` se deduce de su instrumento. Van en una capa por instrumento, aparte de sus bucles, y cuentan entre las 12. `MAX_BOWS` es 128.
- **Gotas (`drops`, dentro del gesto):** tres números por gota, el beat en el que el lápiz pasó por su cuerda, su sitio y su fuerza. Salen siempre de `list_plucks()`. Mientras se dibuja se recuentan en cada fotograma con lo medido hasta ahí (`BowTake.peek()`): 2 ms con medio minuto de gesto.
- **Pulso:** `settle_pluck()` se aplica una sola vez, al levantar el lápiz y solo si la música sonaba al apoyarlo. En pausa, el beat no se toca.
- **Un toque** son tres puntos; por corto que sea, vale. Si el reloj no llega a moverse, la toma lleva `struck`: sin ello, «Volver a ver» lo daría por pintado en pausa y perdería su primera nota.
- **Dibujo:** una malla de cuadros que viajan enteros con su centro. Los shaders los reconocen por `CUSTOM0.w` (`DROP_FLAG`). La punta cambia el tamaño, no el sonido.
- **Goma:** una gota tocada se va entera, con su nota, y un trazo sin gotas desaparece. La máscara tiene 32 tramos: si dos gotas caen en el mismo, la borrada solo calla cuando se van las dos.
- **Apagar (19d):** igual que un arco, de una en una.
- **Archivo:** `FORMAT` 4 si algún trazo o alguna toma lleva `drops`. Sin ellas, como antes. `DRAWING_VERSION` y `kSoundVersion` no cambian, y la ola no se rehace.
- **Tests:** grupo `gotas`, con ventana también el dibujo; la pieza de `cinta`, `obras`, `repeticion`, `rehacer` y `ventana` lleva un barrido y un toque; `_check_painted_plucks()` en `audio_bridge_check.gd`.
- **No tocar sin pedirlo:** la lógica de las gotas, la vuelta cada 4 compases y la goma están validadas con la Wacom.

## Slice 20c, completado («La vuelta de las gotas»), probado con la Wacom
Cada nota, al tocarla y en cada vuelta, eriza su gota como un ferrofluido. Es Godot y el puente: ni `dsp_core`, ni `FORMAT`, ni `kSoundVersion` cambian. Las fórmulas y sus valores, en `docs/HISTORY.md`.
- **Sin hilo:** entre las gotas no hay nada que ver, borrar ni tocar. El recorrido se conserva: ahí brotan las notas que con otro acorde o escena caen entre dos gotas.
- **Dibujo (`drops.gdshaderinc`):** la forma y el pulso, comunes a las dos pieles; cada una pone lo que pinta en `loose_drop()` y `struck_drop()`. Una sola malla para noche y papel. Los `varying` solo se pueden escribir en `vertex()`.
- **Pulsos (`ring()` en `musical_stroke.gd`):** otra malla, un cuadro por nota (`PULSE_FLAG`), que se rehace una vez por vuelta; en cada fotograma solo cambia `chime`: los segundos que lleva la vuelta y cuánto se ve. `LIFE` y `FALL` se repiten en el shader. La gota en reposo sigue debajo, así que al acabar todo queda idéntico.
- **Púas (`spikes_of()`):** de 3 a 5 en el arpa y de 7 a 10 en la celesta, repartidas por igual en su `gesture_range()`. Si cambia el registro de un instrumento, hay que cambiar `SPIKES`.
- **Cuándo (`_follow_plucked()` en `painting.gd`):** sale solo del sitio de la pieza, como en los arcos. La excepción es lo que se toca a mano en directo, que va en segundos reales (`struck_for`) y se eriza también en pausa.
- **Qué notas:** `list_plucks(…, start)` da las de la vuelta que empieza en ese beat de la escena; sin él, las de la primera. `get_section_place()` trae además `scene` y `bpm`, leídos a la vez que el beat. `replay_audio.gd` le pregunta al puente que ha tocado la pieza.
- **Otra escena:** lo que aún sonaba acaba a su paso.
- **Goma:** una gota se lleva toda su parte del recorrido (`_part_of()`), así que con otro acorde no brota nada donde ya no se ve nada. Una cinta del 20b puede repetirse distinta: por eso `DRAWING_VERSION` es 3, y la ola se ha rehecho.
- **Matices:** cada gota lleva los suyos, enteros (`_shade_drops()`).
- **Coste en el PC (128 trazos y 384 notas a la vez, sobre los mismos en reposo):** en la GPU, de 0,3 a 0,6 ms de noche y de 0,1 a 0,2 ms en papel. En la CPU, de 1 a 1,4 ms por fotograma y hasta 10 ms, una sola vez, si las 128 empiezan en el mismo. Se mide con `--only=coste,gotas`.
- **Tests:** grupo `gotas`, con ventana también el dibujo; `audio_bridge_check.gd`, que compara el pulso con el sonido de la partitura; y `video_check.gd`, cuya pieza lleva un barrido.
- **No tocar sin pedirlo:** las gotas en reposo, las púas y sus tiempos están validados con la Wacom.

## Slice 21a, completado («Viola frotada», solo `dsp_core`), aprobado de oído
La viola se toca con el mismo arco que el cello. En el lienzo, el 21b. Donde contradiga al 19a (solo cello, 6 trazos por capa), vale esto.
- **`BowPreset` (`bow_voice.h`):** lo que cambia de un instrumento a otro. `kCelloBow` son los valores de siempre y `kViolaBow`, los de la viola; `BowVoice` es una sola. La curva de presión y los tiempos de la mano son comunes.
- **Timbre:** cálido, con más medios que el cello y sin el brillo de un violín: por encima de 2 kHz es más oscura que las muestras a propósito.
- **`kViolaEven`:** iguala las notas que realza su caja, medida con `kViolaBodyIR` y el filtro a 0,85. Si cambia la caja o el corte del arco, hay que volver a medirla.
- **Límites (`bows_at_once()`):** 6 cellos y 4 violas a la vez, cada uno en su capa (`bow_layer(1)`).
- **El cello:** idéntico bit a bit. Lo vigilan dos huellas de `dsp_test`, en `arcos` y `slice19a`. `kSoundVersion` no cambia.
- **Tests:** grupos `viola` y `slice21a` de `dsp_test` (el último escribe el render).
- **No tocar sin pedirlo:** el timbre de la viola frotada está aprobado de oído.

## Slice 21b, completado («Viola frotada en el lienzo»), probado con la Wacom
Solo Godot. El toque de arco sale también con Acuarela/Spray, y su trazo es de seda. Donde contradiga a los Slices 19b y 19c (solo Carbón/Tiza, 6 arcos entre todos), vale esto.
- **Qué trazo es:** como el del cello en todo (medida, ciclo, goma, apagar, matices, simetría, cinta), con `role` 1 y material propio, `Brushes.SILK` (7). `Brushes.is_wash()` dice cuáles multiplican en papel: la acuarela y la seda.
- **Límites (`Bow.AT_ONCE`):** por papel, 6 cellos y 4 violas. `_let_go_by_engine()` se cuenta para cada instrumento por separado; frotar una viola de más calla a la más antigua de las suyas.
- **En papel (`silk()` en `ink.gdshaderinc`):** aguada con unas tres vetas anchas que van y vienen. Se compila solo en `water.gdshader` y `echo_water.gdshader`. Al volver, el borde se funde hacia dentro y el pigmento se junta en medio; con `wet` a 0, el papel queda idéntico.
- **De noche (`silk()` en `stroke_deform.gdshader`, `bristles` = 3):** velo con unos tres hilos. La vuelta es una onda a todo lo ancho, con el frente largo (`swept_by()`) y su propia duración: `SILK_AGES`, que se repite en `bow.gd` y en el shader.
- **Puntas:** redondas y sin quiebro (`_measure()` en `musical_stroke.gd`), solo en la seda.
- **El pincel de los bucles** ya no se calcula en arcos, gotas ni seda, que lo descartaban. No cambia la imagen.
- **Archivo:** `FORMAT` 5 si algún trazo o alguna toma lleva un arco de viola. Si no, como antes: `MUTED` (4), `BOWED` (3) o `PLAIN` (2). `DRAWING_VERSION` y `kSoundVersion` no cambian, y la ola no se rehace.
- **Coste en el PC (128 trazos largos y a fondo):** de noche, 1,54 ms de GPU, frente a 1,78 en bucle; los del cello bajan de 2,03 a 1,56. En papel, 0,82 frente a 0,85. Con cuatro recorriéndose, 0,01 ms más. Se mide con `--only=coste,seda`.
- **Tests:** grupo `seda`, con ventana también el dibujo y la vuelta; la pieza de `cinta`, `obras`, `repeticion`, `rehacer` y `ventana` y la de `video_check.gd` llevan un arco de viola; y `_check_painted_bow()` en `audio_bridge_check.gd`, con los dos instrumentos.

## Slice 21c, completado («Clarinete soplado», `dsp_core` y puente), aprobado de oído
El clarinete se toca a mano soplando: la presión del lápiz es el aire. En el lienzo, el 21d. Donde contradiga al 19a y al 21a (solo cello y viola), vale esto.
- **Mismo gesto que un arco:** `can_bow()` lo admite, y su capa es `bow_layer(3)`. Valen las mismas órdenes, sitios, ciclo, goma, apagado, foto y partitura; el puente no gana ninguna función (`add_bow_layer(capa, 3)`).
- **`IHandVoice` (`hand_voice.h`):** lo común a `BowVoice` y `BlownVoice`: `follow()`, la curva de presión (`hand_weight()`) y la tabla que iguala las notas (`even_gain()`). En el motor, `Voice::hand` apunta a la que sigue al trazo.
- **Voz (`blown_voice.h`):** la caña, el tubo y el soplo de `ClarinetVoice`, sin envolvente escrita. Lo que los filtros le quitan a la fundamental se le devuelve: el volumen lo decide el aire, no la nota.
- **Flojo y fuerte:** un hilo casi puro, con el aire siempre por debajo de la nota, también al empezar y al irse; al apretar se abre la caña. A fondo el tono baja 3,5 cents (`kSagCents`); el test no deja pasar de 5.
- **Ataque:** de golpe desde el silencio, la lengua (`kTongue`); a mitad de nota, un acento de aire (`kGust`); despacio, nada. `fresh_` distingue los dos primeros.
- **Ligado:** los dedos cambian en unos 8 ms, sin glissando, y casi no hay vibrato.
- **`kEven`:** iguala el registro en dB(A), medido con el filtro a 0,85. Si cambian la caña o los agujeros, hay que volver a medirla.
- **Límites (`bows_at_once()`):** 2 clarinetes, aparte de los 6 cellos y las 4 violas: 12, la mitad de las voces.
- **Cello y viola:** idénticos bit a bit. `kSoundVersion` no cambia.
- **Coste en el PC:** 18 ms de CPU por segundo con 2 clarinetes.
- **Tests:** grupos `soplo`, `sopladas` y `slice21c` de `dsp_test` (el último escribe el render), `audio_device_test` y `_check_blown()` en `audio_bridge_check.gd`.
- **No tocar sin pedirlo:** el timbre del clarinete soplado está aprobado de oído.

## Slice 21d, completado («Clarinete soplado en el lienzo»), probado con la Wacom
Solo Godot. El Lápiz gana el toque «soplo»: la presión es el aire, y el trazo echa vaho mientras suena. Donde contradiga al 19b (solo la vuelta se ve), al 21b y al 21c, vale esto.
- **Qué trazo es:** como los arcos en todo (medida, ciclo, goma, apagar, matices, simetría, cinta), con `role` 3 y material propio, `Brushes.BREATH` (8). 2 a la vez (`Bow.AT_ONCE`), aparte de los 6 cellos y las 4 violas.
- **Dibujo, sin mallas ni pasadas nuevas:** una línea fina con un difumino; la presión abre el vaho, no la línea. En papel, una nube pegada a ella que se recoge (`cloud()`); de noche, jirones que se van (`curls()`). Las dos, en `ribbon.gdshaderinc`. Al acabar, el papel queda idéntico.
- **La cinta es mucho más ancha que la línea:** la goma, los matices, el toque corto y los márgenes miden lo que se ve en reposo (`BREATH_AT_REST` en `musical_stroke.gd`), nunca la cinta.
- **Puntas redondas (`_wholes`, `fullness` en los shaders):** cada vértice sabe cuánto le falta para tener todo su ancho. De noche viaja en `UV.y` (de 1 a 2, con el signo del lado) y en papel, sumado a la carga (`WHOLE_STEPS`, que se repite en el shader). Una nota corta nunca es más ancha que larga (`BREATH_LENGTH`).
- **En directo (`blown_for`):** el vaho sale bajo el lápiz, también en pausa, y se apaga a su paso al levantarlo. En una repetición sale del sitio de la pieza. `BREATH_AGES` y `BREATH_INK_AGES` se repiten en `bow.gd` y en los shaders.
- **Lo que lleva la mano no cede nunca (`by_hand` en `Bow.let_go()`):** es lo que ya hacía el motor; antes, el lienzo podía dar por callado un arco que seguía sonando. Vale también para cello y viola.
- **Archivo:** `FORMAT` 5 también si algún trazo o alguna toma lleva un soplo. `DRAWING_VERSION` y `kSoundVersion` no cambian, y la ola no se rehace.
- **Coste en el PC (128 trazos, frente a los mismos en bucle):** de noche, 0,61 ms de GPU frente a 0,59 y, largos y a fondo, 1,31 frente a 2,18; en papel, 0,20 frente a 0,31 y 0,64 frente a 1,24. Con dos recorriéndose, lo mismo. Se mide con `--only=coste,soplo`.
- **Medir la GPU (`_gpu_time` en `main_canvas_check.gd`):** solo cuentan los fotogramas con el lastre en su sitio. Sin eso, la tarjeta bajaba de velocidad a media prueba y salían cifras hasta tres veces mayores.
- **Tests:** grupo `soplo`, con ventana también el dibujo, el directo y la vuelta; la pieza de `cinta`, `obras`, `repeticion`, `rehacer` y `ventana` y la de `video_check.gd` llevan un soplo; y `_check_painted_bow()` en `audio_bridge_check.gd`, con los tres instrumentos.
- **No tocar sin pedirlo:** el vaho en directo y en la vuelta, en las dos pieles, y su línea en reposo están validados con la Wacom.

## Slice 22a, completado («Arranca en la tablet»), probado en una Redmi Pad 2 Pro
Prueba corta, no el hito móvil. La app arranca y suena; la GPU no llega con el lienzo cargado. Las medidas, en `docs/ROADMAP.md`.
- **APK (`tools/export_apk.py`, `tools/android/export_presets.cfg`):** exporta desde una copia en la carpeta temporal, con las escenas importadas en `res://escenas_privadas`. Ni ellas ni ese APK se versionan ni se comparten.
- **Provisional (`tablet.gd`):** todo se amplía hasta que quepa la barra (`content_scale_size` de 1152 x 648). En el PC, `-- --tablet`.
- **Medidor (`diagnostics.gd`):** apagado de serie, también en el APK. Sale y se va con F3 o manteniendo 1,5 s el contador de trazos de la barra (`toggle_meter()`); con `-- --diagnostico`, desde el principio. Quitado, no existe ni mide. Cada 2 s, en pantalla y en `adb logcat -s godot`, con la palabra MEDIDA. «+32 trazos» carga el lienzo; «Nitidez» cambia `CanvasBackground.pixel_ratio` (con 1, todo como antes).
- **Audio (`audio_meter.h`, `stream_health.cpp`):** `set_metering()` y `read_meter()`. Apagado no hace nada; encendido, el sonido es idéntico bit a bit. Los cortes y la latencia los da AAudio.
- **En la tablet:** las obras van en la carpeta de la app; el `.wav`, en `Android/data/<paquete>/files/Music`, sin diálogo; el vídeo está apagado, y el gesto de volver atrás no cierra la app.
- **Resultado:** 0 cortes y 51 ms de latencia de salida, pero de 3 a 6 fps con 128 trazos. De noche se pinta también el papel que no se ve: es lo primero del 22b. Con el dedo, la presión no cambia nada.
- **Sin resolver a propósito:** segundo plano (el sonido puede seguir), llamadas y Bluetooth.
- **Tests:** `test_meter()` en `audio_device_test`, y `tablet_check.gd`, con ventana, que imita la tablet en el PC.

## Slice 22b, completado («Noche sin papel, latencia y dedo»), probado en la Redmi
- **En la Redmi:** de noche, 60 fps con 20 trazos; en papel, de 60 a 30 fps al llegar a 9 (la hoja vacía gasta de 5 a 12 ms de GPU), sin resolver. Latencia, de 52 a 32-36 ms, sin cortes. Las medidas y lo que falta, en `docs/ROADMAP.md`.
- **Papel tapado (`paper_covered` en `canvas_background.gd`, `_cover_ink()` en `painting.gd`):** con la noche entera, `Strokes` pierde la capa de visibilidad de la tinta y la ventana se la salta; la hoja nocturna la sigue viendo como luz. Vuelve en el mismo fotograma en el que empieza una transición. La imagen es idéntica byte a byte: lo vigila `fondos`, con ventana, en 24 momentos del cambio.
- **Coste en el PC:** 128 trazos de noche, de 5,6 a 2,9 ms por fotograma; largos y a fondo, de 12,8 a 4,5. Se mide con `--only=coste,fondos`, que cronometra fotogramas con la GPU a tope. `_gpu_time` puede apuntarle al lienzo parte del lastre: con el lienzo vacío daba 1,2 o 8,5 ms.
- **Búfer de AAudio (`buffer_tuner.h`, `output_tuner.cpp`):** empieza con el del sistema, baja de ráfaga en ráfaga tras 3 s de sobra y sube en el acto si un bloque cuesta más, antes de cortarse. Tras un corte ya no baja de ahí. Va en su propio hilo: AAudio no deja cambiarlo desde el de audio. En los demás sistemas no arranca. `set_buffer_tuning(false)` vuelve al del sistema.
- **Dedo y lápiz en Android (Godot 4.8):** el dedo llega como `InputEventScreenDrag`, y solo si se mueve; el lápiz, como ratón con su presión.
- **Presión del dedo (`finger_by_speed` en `stylus_input.gd`):** sale de su velocidad, puesta de serie: lento, más ancho. La Redmi manda siempre 0,001, y el tamaño de la huella tampoco cambia al apretar. `FINGER_*` está calibrado para gestos lentos. Solo cambia el camino del dedo; con inclinación cuenta como lápiz. Las muestras de la Wacom son las mismas, una a una (`trazos`).
- **Medidor:** dice de cada toque el `device`, la presión y cuántos valores distintos, y la que usa la app (TOQUE en el registro); del audio, el búfer, la ráfaga, la vía rápida y MMAP. Botones: «+5 normales», «Dedo» y «Búfer».
- **Tests:** `test_buffer_tuner()` en `audio_device_test`, `fondos` y `trazos` del lienzo y `tablet_check.gd`.

## Slice 22c, completado («Papel ligero»), medido en la Redmi
Solo Godot. El dibujo no cambia, y `FORMAT`, `DRAWING_VERSION` y `kSoundVersion` tampoco. Las medidas, en `docs/ROADMAP.md`.
- **En la Redmi:** en papel, 60 fps con 15 trazos y 57-58 con 20 (60 sin el medidor); al empezar, 50 y 30. Con 128 trazos sigue sin llegar: 87 ms de GPU.
- **Un shader por material (`MEDIUM` en `ink.gdshaderinc`):** `shader_variants.gd` cambia el número de su `#define` y `stroke_paints.gd` crea el material la primera vez que hace falta. Lo que cambia para todos se dice con `paints.tell()`, nunca material a material. Si algo cambia el `medium` de un trazo, tiene que darle también su material (`paints.ink()`).
- **Lo vacío no se calcula, con el mismo resultado.** No poner condiciones delante de `hash()` ni cambiar el orden de sus cuentas: con el redondeo cambian de forma las gotas ya pintadas.
- **Por vértice:** lo que es igual en todo el trazo (`same`, `tint`, `ghost_strength`) y las pasadas del Lápiz (`path_*`, `worn_*`).
- **Hoja de día (`_choose_day_sheet()` en `canvas_background.gd`):** variante `STILL` si no hay transición ni forma de paisaje en curso.
- **Eco:** los tramos que no lo llevan no se pintan (`_with_echo()` en `stroke_shades.gd`). `NO_ECHO` se repite en los dos shaders.
- **60 fps fijos solo en Android (`project.godot`):** `run/max_fps.android` y `swappy_mode` a 0. Sin ellos, la tablet se atascaba a 30 fps.
- **Botón «Perfil» del medidor (`profile.gd`):** unos 4 minutos sin tocar la pantalla, en un lienzo nuevo que no se guarda. El resultado sale en pantalla y en `adb logcat -s godot`, con la palabra PERFIL. Con la tablet bloqueada, nada de lo medido vale.
- **Imagen en el PC, antes y ahora:** en los bordes del Lápiz, 8 niveles de 255 como mucho en unos 250 píxeles; en lo demás, 1.
- **Tests:** `profile_check.gd`, con ventana. En `seda` y `soplo`, con ventana, la comprobación de que la vuelta cambia por donde pasa y no por delante falla a ratos; la de `seda` ya fallaba antes.

## Publicación
El repositorio es público: nada del pack, ni derivado de él, puede entrar en un commit, en la página ni en una versión.
- **Armonías propias (`godot/harmonies/`):** 24, tres por bioma y todas en A A B B. Las escribe `python tools/write_harmonies.py --check`, que las prueba en el motor; no se editan a mano. Solo se usan si no hay ninguna importada (`or_own()` en `scene_library.gd`). Aprobadas de oído en la Redmi: no tocarlas sin pedirlo.
- **Icono:** la medusa de Neo-Soul, con `python tools/bake_art.py icon`. Android usa también una silueta (`android_mono.png`); si falta, sale el logo de Godot.
- **APK público:** `python tools/export_apk.py --without-scenes`. Falla y se borra si lleva alguna escena que no sea propia. Subir `version/code` en cada versión y no cambiar nunca el paquete ni la firma: las tablets perderían sus obras.
- **Versión:** en GitHub Releases, siempre con el nombre `chroma_orchestra.apk`, que es el que enlaza la página.
- **README:** `README.md` (inglés, el principal) y `README.es.md` dicen lo mismo, sección por sección: se cambian siempre a la vez.
- **Licencia:** MIT (`LICENSE`) para el código. `godot/art/`, `tools/art/` (los scripts que lo dibujan), las imágenes de `docs/media/` y el vídeo de demostración quedan fuera, con todos los derechos reservados; `LICENSE` lleva solo el texto estándar, para que GitHub lo reconozca. Lo de terceros, en `THIRD_PARTY_NOTICES.md`. El APK 0.1 no lleva avisos; el siguiente debe llevar esos y los del motor y sus librerías (`Engine.get_license_text()` y `Engine.get_copyright_info()`).
- **Página (`docs/index.html`):** GitHub Pages sirve la carpeta `docs/`. No hay versión web de la app: el motor de audio es nativo.

## Próximos slices
Principios fijos y detalle en [`docs/ROADMAP.md`](docs/ROADMAP.md): leerlo antes de planificar un slice nuevo y anotar allí las ideas futuras. El siguiente es el 22d: encontrar el tirón de medio segundo al pintar los primeros trazos en la tablet, que puede ser el shader o el sonido.
- **A discutir, sin decidir:** dos modos de lienzo.
- **Aparcado:** puzles sensoriales opcionales, detrás de todo lo anterior y hasta que el dibujo libre esté redondo por sí solo.
