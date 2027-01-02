# SingBing design system

SingBing is a free Mac music player for a 16-inch OLED touchscreen. Two rounded pieces float on black: a page of glass cards over a slowly moving color field, and a control strip that behaves like hardware. All sizes are in points on a 1728 × 1117 window. Status: stage 1 (foundations, Outline buttons, strip). Elements, Command+K and the app icon follow.

Settled on 1 January 2027: Console's Now Playing and strip, Atlas's library with a queue toggle, Outline keys, volume roller, no knobs or dials, rounded corners everywhere, strip dockable to any edge, black or frosted gaps.

## Principles

1. **Two pieces on black.** The page piece and the strip never touch. `gap-piece` (14 pt) separates them and frames the window.
2. **One lit color.** Only `scheme-accent` glows: the Outline ring, lamps, the played part of the bar. Everything else is white ink at four strengths.
3. **Nothing rotates.** Every control is pressed, swiped or dragged in a straight line.
4. **No square corners.** Five radii, all continuous (`.rect(cornerRadius:style: .continuous)`).
5. **Calm by default.** The field drifts. It never flashes and has no hot spot.

## Color

Roles are fixed. Four of them are composed per album: `scheme-deep`, `scheme-field-1`, `scheme-field-2`, `scheme-accent`. The three themes in the tokens are examples of those four: Idle, Echo and Ember.

### Composing the scheme (run once per cover, cache by cover hash)

1. Scale the cover to 64 × 64. Convert to OKLCH. Cluster with k-means, k = 5, weighted by area. Drop clusters under 4% of the area.
2. Measure: mean lightness `Lm`, mean chroma `Cm`, highest cluster chroma `Cx`, hue spread of clusters with C ≥ 0.06.
3. Choose the pairing, first match wins:

| Test | Pairing |
|---|---|
| No cover yet | Invent |
| `Lm` > 0.88 and `Cm` < 0.04 | Shade |
| `Cm` < 0.03 | Ember |
| Two or more clusters with C > 0.20 and hues 60° to 150° apart | Mediate |
| Four or more clusters with C ≥ 0.06 more than 40° apart | Anchor |
| `Cx` < 0.09 | Lift |
| Hue spread < 40° | Counterpoint |
| Otherwise | Echo |

4. Build the four roles. `h1` is the hue of the largest chromatic cluster, `h2` of the second.

| Pairing | field-1 (L 0.42) | field-2 (L 0.40) | accent (L 0.80, C 0.15 to 0.19) |
|---|---|---|---|
| Echo | `h1`, C clamp 0.10 to 0.16 | `h1` + 40° toward `h2`, C 0.10 | hue of the most chromatic small cluster |
| Counterpoint | `h1`, L 0.40, C 0.11 | `h1` + 150°, L 0.34, C 0.08 | `h1` + 180° |
| Ember | hue 265°, C 0.035 | accent hue − 20°, L 0.28, C 0.08 | by tempo: ≥ 140 BPM 35°, 100 to 139 75°, under 100 or unknown 200° |
| Lift | `h1`, C 0.13 | `h2` or `h1` + 50°, C 0.11 | `h1` + 180° ± 20°, away from `h2` |
| Mediate | hue of the largest neon, L 0.36, C 0.14 | second neon, L 0.30, C 0.09 | the largest neon, L 0.78, C 0.19. Third neon only as visualizer sparks |
| Shade | faint tint hue (230° if none), L 0.44, C 0.09 | that hue + 35°, L 0.36, C 0.09 | same hue, L 0.86, C 0.13 |
| Anchor | largest cluster by area, C 0.13 | second by area, C 0.11 | most chromatic remaining cluster |
| Invent | hue = hash of artist name mod 360, C 0.11 | that hue + 40°, C 0.09 | that hue + 180° |

`scheme-deep` is always OKLCH(0.13, min(0.04, C of field-1), hue of field-1). Key (major or minor) shifts field hues by +6° warm or −6° cool.

5. Guard: raise accent L until it reaches 7:1 on `scheme-deep`. Cap field L at 0.46. Text only ever sits on `glass-fill`, the strip, or black, never on the bare field. An accent never has less than C 0.11 or more than L 0.86, so it can't look white beside white text.
6. The user may pick another pairing for an album. Store the choice per album.

A change of scheme crossfades all four roles over 600 ms, ease in-out.

### Missing covers

Protected downloads and some other songs carry no cover, and online covers can take about 20 seconds an album. Until one arrives draw a generated cover: the Invent scheme, field-1 to field-2 diagonal gradient, the album's initials in `title-card` at `ink` 90%, and a Halftone dot corner in accent at 40%. No spinner. When the real cover arrives crossfade in 400 ms and recompose the scheme.

## Type

The app uses the system font only, so nothing is downloaded or bundled: **SF Pro, condensed width, heavy** for titles (`Font.system(size:weight:.heavy).width(.condensed)`), **SF Pro** for reading, **SF Mono** for numbers and labels (`.monospaced()`). This page previews with Archivo, Bricolage Grotesque and IBM Plex Mono as web stand-ins of the same proportions. Flush left always. Titles never center. Labels are mono, uppercase, tracking 0.10 em, `ink-3`. Times use tabular figures.

## Shape and space

Radii: piece 38, card 28, key 26, row 14, pill. Spacing steps: 4, 8, 12, 16, 24, 32. Card padding is 24. Page padding is 32. Gaps between cards are 24. No hit area under 44 × 44.

## Materials

| Surface | Build |
|---|---|
| Gap, full screen | `black`. Option: frosted with the live scheme (field-1 and field-2 at 62% over #0a0a0c) |
| Gap, in a window | System frost that blends with what is behind the window (`NSVisualEffectView`, behind-window). Option: black or scheme |
| Page piece | `scheme-deep`, the field on top, drawn in Metal |
| Glass card | Liquid Glass, interactive, with `glass-fill` scrim, 1 pt `glass-stroke`, inner top `glass-highlight`, `shadow-glass` |
| Strip | Solid, not glass: vertical gradient `strip-top` to `strip-bottom`, 1 pt `strip-stroke`, inner top highlight white 16% |
| Reduce Transparency | Glass becomes #14161c solid with the same stroke |

## The field and motion

Three ellipses far larger than the page (95 × 140%, 90 × 150%, 95 × 115% of the page), radial falloff to clear, colored field-1, field-2 and accent at 24%. Each drifts, stretches (0.8 to 1.2 per axis) and turns (±30°) on its own period: one, 1.3 and 0.8 times the drift period.

| Quantity | Value |
|---|---|
| Drift period | 8 bars, clamped to 10 to 34 s. No tempo: 34 s |
| Bar swell | whole field dims by `amp` and returns once per bar, sine |
| `amp` | Calm 0, Standard 0.03 to 0.10 by song pace, Vivid 0.14, all × beat trust |
| Beat trust under 0.35, or a protected song | no beat response at all. Drift only, and field hues turn ±8° with position in the song |
| Sections | at each section start turn field hues 15° over 2 s. The progress bar shows no section marks |
| Press | scale 0.96, 90 ms ease-out, release 180 ms spring |
| Hover | lit in 120 ms, dark again in 200 ms. How strongly: see "One shape, one light" |
| Panels and cards | spring, response 0.35, damping 0.85 |
| Reduce Motion | Still preset: composed scheme, no drift, no swell |

Drawing stops when the window is hidden or playback is paused. Frame rate follows how much is moving.

## Buttons: the Outline style

The one primary action in any view wears a lit ring. Everything else is quiet.

| Kind | Rest | Hover | Pressed | Disabled |
|---|---|---|---|---|
| **Ring** (primary: pause or play, Play on an album, Done) | clear fill, 3 pt `scheme-accent` stroke, label or symbol in accent, `glow-accent` | fill accent 10% | fill accent 18%, scale 0.96 | stroke and symbol `ink-off`, no glow |
| **Tonal** (Shuffle, Play next, chips) | white 14%, `ink` | white 22% | white 30%, scale 0.96 | 38% |
| **Quiet** (previous, next, icons, tabs) | symbol or label only, `ink` | white 7% | white 14%, scale 0.96 | 38% |
| **Link** (an artist's name) | label only | underlined | 82% | 38% |

Focus from the keyboard: a 2 pt white ring 2 pt outside the shape, never the system's blue one. Text buttons are pills 44 pt tall with 18 pt side padding, `control` type. One Ring per view, at most.

### One shape, one light

Every control, row and tile has exactly one shape behind it. The pointer, a press, being selected and being the playing song change only how strongly that one shape is lit in white. No state adds a second box, a border or another color, and nothing of the system's own selection, focus or hover look is used in the window.

| | Rest | Hover | Pressed |
|---|---|---|---|
| Row, tab, icon | 0 | 7% | 14% |
| The playing song | 13%, title and three bars in accent | 17% | 21% |
| Selected | 22% | 26% | 30% |
| Selected while the window is behind | 14% | 18% | 22% |

A selected title stays white. Text under 20 pt in the accent uses a second step of the same color that reaches 4.5:1 on the ground it stands on (`Scheme.accentTextColor(on:)`), and frosted cards have black 35% under the glass for it. In a segmented bar one thumb lies under the chosen word and slides to the next. A tile with a picture is never lit from behind: it lifts, and a chosen one wears a 2 pt accent edge.

### Dragging songs

- A row is picked up after 4 pt with the mouse, or after a finger rested on it for 250 ms. It turns opaque (`lifted`), 3% larger, with a shadow, and follows the pointer above everything in the window. Outside its list it shrinks to 300 pt.
- The others move apart at once and close where it came from. The gap is as tall as the row, with a dashed edge, and follows the middle of the dragged row. Numbers count along.
- Let go, it flies into the gap, and only then does the order change. Escape, or letting go where nothing takes it, brings it back.
- Several selected songs go together: the top one is seen, the edges of two more below it, and a pill with their number.
- Near the top or bottom the list scrolls by itself, faster toward the edge.
- Songs, covers and whole lists from the library open the same gap in the queue and in playlists. The card they are over gets an accent edge.
- Every drag can be undone, by the button that says so for 6 s and with ⌘Z.
- Without the mouse: ⌥↑ and ⌥↓ move the selected songs, and VoiceOver has Move Up and Move Down.

## The customization menu

It opens with the paintbrush and stands beside the page, with the same gap and corners as the strip. The page becomes narrower and is laid out anew. The menu covers nothing. It is 480 pt wide, 400 where the page would fall below 1100, and 364 in the smallest windows. Below 900 pt of page the queue folds away until the menu closes. It stands on the right, or on the left if the strip is on the right.

Every choice in it changes what is on the screen, or it isn't offered: a Now Playing layout opens Now Playing, "Brighter highlights" is there only while a visualizer has nothing above it, switches that the playing song has no data for are dimmed and say why. A chosen visualizer is always seen: on the stage in Stage, in its card in Party, behind the page everywhere else. Unlit parts of a visualizer are exactly black.

Intensity runs from 0 to 1, with Still at 0, Calm at 0.35, Standard at 0.55 and Vivid at 0.9. Each name is centered under its place on the slider.

## Control strip

Solid piece, 152 pt tall at top or bottom, 180 pt wide at left or right, radius 38, side padding 32, 26 pt between groups. The same on every page. Order, leading to trailing:

1. **Cover button**, 93 × 93, radius 26. Opens Now Playing.
2. **Transport**, Outline: previous 86 × 80 Quiet, pause 128 × 80 Ring with radius 26, next 86 × 80 Quiet. Symbols 36 pt with rounded corners.
3. **Progress**, fills the rest. Song title (`control`, bold) and artist (`ink-2`) above. Rounded bars 3 pt wide with 3 pt gaps, heights from the loudness curve between 30% and 100% of 64 pt. Played bars accent, the rest `wave-rest`. Playhead 8 pt wide, white, accent glow. No section marks. Elapsed and remaining in `time` at the ends. Tap to jump, drag to scrub, drag away for fine control, two-finger swipe moves 10 s. No analysis: all bars 34% tall.
4. **Mode icons**, in one row: Shuffle, Repeat, Stop after. The symbol alone, 23 pt semibold, in a 50 × 60 pt touch area, in the same white as previous and next. On: accent with a soft glow and a 5 pt lamp under it. Repeat one has a 1 in the symbol. Shuffle by albums or spaced, and stopping after the album, show that word in place of the lamp. Name and state in the tooltip and for VoiceOver. Lamp switches stay in panels only.
5. **Volume**: `label` VOLUME and the number in `level`, ten lamps 9 pt wide stacked upward (lit in accent), then the roller 172 × 96, radius 26: horizontal ridges 3 pt light (#4a4c55) and 5 pt dark (#17181c), darkened toward top and bottom edges. Swipe up or down, scroll over it, or drag. 1 pt of travel is 0.5%. A flick coasts with friction, tick every 5%. Tap mutes.

Docked left or right the same groups stack top to bottom, the transport becomes a column (pause 86 × 110), and the bar runs top to bottom with horizontal bars.

## For the build

Exact values are in `tokens.json`. The app's Swift is written by the build from this document. The files in `swift/` are an unbuilt reference for stage 1 only and are not app code.

## Elements (stage 2)

| Element | Rules |
|---|---|
| **Top bar** | 46 pt tall, 12 pt from the top of the page and 16 pt above the cards, same on every page, top left first. Glass `SegmentBar` 46 tall with Library, Playlists, Now Playing (order set in Settings, also ⌘1 to ⌘3), then a round search button 46, spacer, glass pills: Queue (accent text when on), "Playing from <album>", Appearance. |
| **Side menu** (library) | 250 wide glass card. Search field first, then Artists, Albums, Songs, Genres, Composers, Recently added, then Playlists, then Shelves (Apple Music, Needs review) with mono counts in `ink-3`. Rows 44 tall, radius 14, selected `fill-selected`. Now Playing is not listed here. |
| **SongRow** | 66 tall with a 52 thumb, 52 tall with a mono track number. Title `row-title`, subtitle `caption` in `ink-2`, duration mono in `ink-3`. Playing: title in accent, three small bars over the thumb, fill as in "One shape, one light". History rows in `ink-off`. Protected songs carry a hairline "APPLE MUSIC" badge, never a warning color. |
| **CoverArt** | Radius 14 for thumbs and tiles, 26 on the strip, 28 for the large cover, 1 pt white 10% edge. Missing art shows the generated cover and crossfades in 400 ms when art arrives. |
| **SearchField** | 46 tall, `fill-2`, radius 14, magnifier, ⌘K key hint on the right. Focus ring 2 pt white. A tap or ⌘K or ⌘F opens the Command+K panel with the cursor in it. |
| **CardFrame** | Glass card, radius 28, padding 24, head is either a mono label or pill tabs 38 tall. Cards never nest. |
| **Queue card** | Two lanes: "Up next, added by you" above "Playing from <album>", History folded above. Footer in mono: time left, end time, Undo ⌘Z. Songs are dragged by any part of their row. A click plays, ⌘ and ⇧ select, Delete removes. |
| **Lyrics** | Every line is laid out once, 32 pt on 40, 14 apart, broken at 80% of the width. The line that is sung is drawn at 125% and fills in the accent from left to right; sung lines are white 38%, coming ones 62%. It rests one third down the card. The text glides to each new line (response 0.55, no bounce), stays for 4 s after somebody scrolls, and a small "Now" leads back. A line under the pointer gets one chip with its time, which glides from line to line, never an underline. A silence of more than 8 s is a row of three dots. Words without times move evenly with the song. None: the Album tab opens instead. |
| **Layouts** | Fixed first: Default (cover 25%, lyrics and credits, queue 29%), Stage (visualizer fills the page, title bottom left, above it the line before, the line that is sung at 43 pt, and the line after), Party (cover 34%, large queue 38%, visualizer and clock 28%). The card editor comes later. |

## Command+K

One panel finds music and runs the app. ⌘K from anywhere, ⌘F, or a tap on any search field opens it: glass, 760 wide, radius 28, 140 pt from the top, over a 45% black scrim. Field 68 tall with 22 pt text.

- Empty: Recent picks, then suggested commands for the current page.
- Typing: groups in order Commands (4), Songs (5), Albums (3), Artists (3), Playlists (3). Rows 54 tall with a 36 pt symbol tile; the selected row has `fill-selected` and its symbol in accent.
- `>` first shows commands only. Filters: `artist:` `album:` `genre:` `year:` `bpm:90-110` `is:protected` `is:missing-art`.
- Keys: Up and Down move. On music, Return plays, ⌘Return plays next, ⌥Return adds to the queue, Right Arrow shows it in the library. On a command, Return runs it. Escape clears, then closes.
- Commands take values from the text: "volume 40", "sleep 30", "strip left".
- Command set: transport, shuffle, repeat, stop after, volume, mute, go to each page, queue show and clear, strip to each edge, motion preset, visualizer, layout, color pairing, gaps, sleep timer, rescan, Settings, Help. Every command is also in the Mac menu bar.

### Command+K states

| State | Look |
|---|---|
| Closed | Nothing on screen. Search fields show the ⌘K hint. |
| Open, empty | Label "Recent" with up to 5 rows, then "Suggested" with 4 commands for the page. |
| Typing | Groups with mono labels. First row selected. Results update on every keystroke, with no spinner. |
| No match | One line in `ink-3`: Nothing found. Try an artist, a song, or a command such as "strip left". |
| Value command | Row title shows the value live: "Volume 40", "Sleep timer 30 min". Out of range values clamp. |
| Footer | Key hints for the selected row on the left, "> Commands only" and "esc Close" on the right, 46 tall. |

Opens with a spring (response 0.35, damping 0.85) from 97% scale and fades. Reduce Motion: fade only.

## App icon and marks (stage 3)

Files in `icon/`: `AppIcon-1024.png` (full-bleed square for Icon Composer or the asset catalog; macOS applies its own corner mask), `AppIcon-rounded-1024.png` (preview with the Mac shape), `mark.svg` (one color, for the About window, menu bar and empty states), `icon.svg` (source).

The mark is the Outline ring holding five progress bars: the app's primary control and its progress bar in one shape. Nothing in it comes from another product.

| Rule | Value |
|---|---|
| Ground | `#050B16` with two broad field shapes, `#1D4F9C` upper left and `#0E7C86` lower right |
| Ring | rounded rectangle 560 × 400 on the 1024 canvas, corner 132, stroke 34, `#FFB547`, soft glow |
| Bars | five, 44 wide, fully rounded, heights 120, 210, 150, 250, 96, white; the second bar from the left is `#FFB547` |
| One-color mark | same ring and bars in a single color, no glow. Smallest size 16 pt, where the bars drop to three |
| Clear space | half the ring height on every side |
| Wordmark | "SingBing" in the system font, condensed, heavy, tracking −1%, set flush left to the right of the mark. Never outlined, never on a gradient of its own |
| Do not | rotate the mark, recolor the bars individually, or place it on a photo without the ground |

## What makes it feel finished

Every new control and page is checked against this list, in the real window, by comparing it at rest, under the pointer, pressed and afterwards.

| Area | The rule |
|---|---|
| **Pointer** | Everything that can be clicked lightens under the pointer within 120 ms. What can't be clicked doesn't. |
| **Press** | The press shows at once and for at least a moment, so a quick click is seen too. |
| **Result** | A click whose effect is elsewhere says what it did: "Added" in the button, or one short notice at the bottom. |
| **State** | On, selected, playing and disabled each look different, and never by color alone. |
| **Mouse** | Right click opens a menu on every song, album and playlist. Command and Shift select several. What is dragged shows its name or count, and the target lights up. |
| **Keyboard** | Arrow keys move through lists, Return plays, Space pauses, Escape goes one step back, Command+A selects all. Focus is a white ring. |
| **Undo** | Command+Z takes back every change to the queue, playlists and the look. What can't be undone asks first. |
| **Waiting** | Anything longer than about half a second shows that it is working. Nothing blocks the music. |
| **Nothing there** | An empty page says why and offers the next step. |
| **Errors** | One notice in plain words with what to do. Never one after the other. |
| **Motion** | Panels and pages move with springs and can be interrupted. Reduce Motion replaces movement with a fade. |
| **Memory** | The window, the page, the queue, the song and its position are back at the next start. |
| **Reading** | Text stays readable over every visualizer at the strongest energy, and with Increase Contrast. |
| **VoiceOver** | Every control has a name, and its state is spoken. |
| **Mac** | Every action is in the menu bar with its key. Tooltips name the key too. |
| **Window** | The color runs to the window's edge. Only the gap between the page and the strip shows through. In full screen the black frame stays, except at the top of a screen with a camera: the Mac keeps that strip black itself. |

Starting something new replaces the queue. "Bring back" beside Clear, or Command+Z, returns the old one while the new song plays on.
