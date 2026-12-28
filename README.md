# Quadrille

Graph paper for the Mac, where every line has a real size. Sketch first, then type the sizes in.

![A floor plan with its sizes showing](docs/plan.png)

- **Just start drawing.** Drag a wall, type `12' 6"`, press Return. Joined walls follow, so rooms stay closed and square.
- **Fix the scale later.** Pick any line, say how long it really is, and the whole drawing rescales to match.
- **Rough until settled.** Shapes look hand-drawn until you give them a size, then turn clean.
- **Any size of project.** Houses with several floors, circuits on a 0.1" grid, or small parts down to 1/16".
- **Square, dot and true isometric paper**, in feet and inches, metric or decimal inches.
- **3/4 view.** See the plan standing up, from any of four corners, with floors and pencil shading. Light it with the real sun by time of day and season to see what reaches indoors.
- **Wall view.** Double-click a wall to face it, then slide its doors and windows around, pull their corners or draw new ones. They line up with each other, the floors and the peak. Arrow keys go on to the next wall, and Esc goes back to the plan.
- **Garage doors.** Pick Garage for a selected door, or just make a door 7 feet wide or more. The plan shows where it hangs overhead when it's open.
- **Windows of any shape.** Facing a wall, click out the corners with the Polygon tool, or let a window fill itself up to the roof with an even border.
- **Skylights.** Click a roof slope with the Window tool, or double-click the slope to face it and place one exactly. They let the real sun in.
- **Areas.** Give a closed shape a dashed outline and it is a floor: a porch, or the dining corner of an open room. A dotted outline is landscape: a garden or driveway. Write inside to name it.
- **Basements and slopes.** Add a floor below and it is underground. Mark how far the ground is below the main floor for a half-basement, or mark two spots to set the house on a hillside. A mark inside a dotted shape, like a driveway, makes just that shape level. The 3/4 view breaks the ground away to show what is in it.
- **Roofs.** One click covers the house, wings and all. A-frame, gable, hip, shed or flat, with slopes typed like `6/12`. Lift part of it away in the 3/4 view to see the rooms and loft inside.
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
| `U` | Stairs | `F` | Roof |
| `G` | Ground mark | | |

House drawings use the keys above. Blank paper and drawings of small parts leave out walls, doors, windows, stairs, roofs and ground marks. Circuits have their own set:

| Key | Tool | Key | Tool |
| --- | --- | --- | --- |
| `W` | Wire | `E` | Battery |
| `R` | Resistor | `K` | Switch |
| `C` | Capacitor | `G` | Ground |
| `D` | Diode | `B` | Block |

## Files

Drawings are `.quadrille` files: plain JSON, with every length in inches.

## Using it with Claude

Claude's Mac app can read and draw house plans in Quadrille while you edit the same drawing by hand.

1. Run `./build.sh`, then open `build/Quadrille.app` once.
2. Open `build/Quadrille.mcpb` with the Claude app and choose Install.
3. Ask for something: "Start a house drawing with a 12 by 14 kitchen and a dining room to the east."

Room sizes are clear inside sizes. Claude's additions arrive in pencil, and it checks with you before changing anything you have settled. Undo takes back one step of Claude's at a time. For now it works on floors, rooms, areas, doors, windows, skylights, stairs, roofs and the lie of the land, and can look at the plan from above or in the 3/4 view, or at one wall straight on.

The connection stays on your Mac, but whatever Claude reads from a drawing becomes part of that chat.

## License

[MIT](LICENSE)

The handwriting is [Architects Daughter](https://fonts.google.com/specimen/Architects+Daughter) by Kimberly Geswein, under the SIL Open Font License (`fonts/OFL.txt`).
