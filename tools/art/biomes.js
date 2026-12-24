// Lo que las ilustraciones necesitan saber de cada bioma. Los colores de los trazos son de
// godot/scripts/stroke_palette.gd. «Brasas» es la escena propia que se ofrece si no hay importadas.
const BIOMES = [
  { name: "Ambient", creature: "cloud", night: false }, { name: "Clásica", creature: "snail", night: false },
  { name: "Neo-Soul", creature: "jelly", night: true }, { name: "Folk", creature: "sun", night: false },
  { name: "Gospel", creature: "flame", night: true }, { name: "Jazz", creature: "cat", night: true },
  { name: "Pop", creature: "popcorn", night: false }, { name: "Techno", creature: "star", night: true },
  { name: "Brasas", creature: "flame", night: true },
];
