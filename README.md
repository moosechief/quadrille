# Quadrille

Graph paper for the Mac, where every line has a real size. Sketch first, then type the sizes in.

![A floor plan with its sizes showing](docs/plan.png)

- **Just start drawing.** Drag a wall, type `12' 6"`, press Return. Joined walls follow, so rooms stay closed and square.
- **Fix the scale later.** Pick any line, say how long it really is, and the whole drawing rescales to match.
- **Rough until settled.** Shapes look hand-drawn until you give them a size, then turn clean.
- **Any size of project.** Houses with several floors, circuits on a 0.1" grid, or small parts down to 1/16".
- **Square, dot and true isometric paper**, in feet and inches, metric or decimal inches.
- **3/4 view.** See the plan standing up, from any of four corners.
- **Export** a PNG, or a PDF at an exact scale that splits across sheets.

![The same plan in the 3/4 view](docs/three-quarter.png)

## Build it

Needs macOS 14 or later and Apple's command line tools (`xcode-select --install`). Full Xcode isn't required.

```sh
./build.sh   # makes build/Quadrille.app
./test.sh    # runs the tests
```

## Keys

| Key | Tool | Key | Does |
| --- | --- | --- | --- |
| `V` | Select | `S` | Settled or rough |
| `H` | Hand (or hold Space) | `I` | Keep sizes on show |
| `W` | Wall | `Shift` | Keep lines straight |
| `D` | Door | `Option` | Drag a wall free of its neighbors |
| `N` | Window | `Tab` | Go from width to depth |
| `L` | Line | `⌘G` | Group |
| `R` | Rectangle | `⌘L` | Lock |
| `O` | Ellipse | `⌘D` | Duplicate |
| `P` | Polygon | `⌘3` | 3/4 view |
| `T` | Text | `⇧⌘C` | Copy as picture |
| `M` | Tape measure | `⌘P` | PDF to scale |

House drawings use the keys above. Blank paper and drawings of small parts leave out walls, doors and windows. Circuits have their own set:

| Key | Tool | Key | Tool |
| --- | --- | --- | --- |
| `W` | Wire | `E` | Battery |
| `R` | Resistor | `K` | Switch |
| `C` | Capacitor | `G` | Ground |
| `D` | Diode | `B` | Block |

## Files

Drawings are `.quadrille` files: plain JSON, with every length in inches.

## License

[MIT](LICENSE)
