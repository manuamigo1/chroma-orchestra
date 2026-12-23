\# CLAUDE.md — Chroma Orchestra (App de Pintura Musical Generativa)



\## Visión del proyecto

App interactiva de pintura musical multiplataforma (prototipo en escritorio con Wacom Intuos; objetivo final Android e iOS). El usuario dibuja trazos luminosos estilo Flame Painter sobre fondo negro; cada trazo es un objeto vivo vinculado a una capa orquestal generativa sincronizada a un reloj maestro y una armonía global. En modo reproducción, deformar el lienzo manualmente (lápiz/dedo) o con moduladores anclados (remolinos) deforma visualmente solo los trazos cercanos y modula su audio en tiempo real.



\## Stack fijo

\- \*\*Gráficos, Input y App:\*\* Godot 4.x (renderer `Mobile`, `hdr\_2d = true` para Bloom 2D).

\- \*\*Audio y Motor Musical:\*\* C++20 compilado vía CMake como GDExtension (`godot-cpp`) usando `miniaudio` (header-only) para salida de baja latencia independiente del hilo gráfico.

\- \*\*Instrumentos (100 % generativos, cero samples):\*\* Piano, Violín, Viola, Cello, Clarinete, Fagot, Oboe.



\## Reglas arquitectónicas innegociables

1\. \*\*Separación estricta de capas:\*\* `dsp\_core/` NO puede incluir headers de Godot ni de `godot-cpp`. Debe compilar y pasar tests unitarios de forma autónoma.

2\. \*\*Audio Real-Time Safe:\*\* Dentro del callback de `miniaudio` está estrictamente prohibido: `new`, `delete`, `malloc`, `std::vector::push\_back` con realocación, `std::mutex`, syscalls o logs. Toda memoria de voces y líneas de retardo se pre-asigna al arrancar.

3\. \*\*Comunicación Lock-Free:\*\* Godot envía eventos discretos (crear/borrar trazo, cambiar acorde) y parámetros continuos (pesos de `ForceField` por capa en rango `\[0.0, 1.0]`) al hilo de audio EXCLUSIVAMENTE mediante colas SPSC lock-free. Todos los parámetros continuos deben suavizarse por muestra (one-pole smoother) para evitar \*clicks\*.

4\. \*\*Trazos vectoriales, nunca bitmaps:\*\* Cada pincelada es un objeto `MusicalStroke` (spline, grosor, ID de instrumento, patrón rítmico-melódico relativo al acorde). Los efectos visuales se calculan en GPU mediante shaders deformados por un array de hasta 12 `ForceField` (manuales o automáticos).

5\. \*\*Presupuesto móvil:\*\* Máximo 12 capas simultáneas activas. Cada capa tiene FX ligeros de inserción (filtro SVF, trémolo AM, pitch wobble por delay modulado) y envíos (\*sends\*) a una única Reverb y un único Delay globales compartidos.

6\. \*\*Abstracción de entrada:\*\* Toda interacción pasa por `stylus\_input.gd` normalizando ratón, Wacom Intuos, Apple Pencil y pantalla táctil a `(pos, pressure, tilt, velocity, is\_down)`.



\## Convenciones de trabajo con Claude Code

\- Trabajar siempre por \*\*cortes verticales pequeños\*\*. No generar pantallas, menús ni los 7 instrumentos a la vez si el hito activo no lo pide.

\- Antes de escribir código complejo, proponer un plan breve (máx. 8 líneas) con los archivos que se van a crear/tocar.

\- Cada cambio en `dsp\_core/` debe incluir un test ejecutable (o render corto a `.wav` para inspección) antes de integrarlo en Godot.



\## Hito actual: Slice 1 ("Un trazo, un sonido, una deformación")

\- \[ ] Estructura CMake + `dsp\_core` con `miniaudio`, `MasterClock` (120 BPM), 1 voz de prueba (`BowedStringVoice` simplificada) y rack FX (SVF + Reverb send).

\- \[ ] Puente GDExtension mínimo (`audio\_bridge`) exponiendo `add\_stroke`, `set\_playing` y `update\_layer\_modulation`.

\- \[ ] Escena Godot 4 con fondo negro, Bloom 2D (`hdr\_2d`), dibujo de 1 spline luminosa con presión de Wacom.

\- \[ ] Modo Play + gesto manual de deformación: arrastrar el lápiz sobre el trazo deforma sus vértices en el shader y modula el filtro SVF + envío de reverb de esa capa en tiempo real.



