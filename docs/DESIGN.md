# Dă-i design system

A graphite backdrop, glass cards, one list, and a two-stop colour per tool.
Tokens and shared components live in `Sources/SpaceShift/Theme.swift` and
`Components.swift`; views take every colour, size and font from there.

## Principles

1. **One list.** Each tool is a row: icon, name, what it is doing now, and its
   switch. Rows open in place, one or all at once, to show their settings. The
   menu bar panel is the same rows with only the quickest control.
2. **Colour belongs to a tool.** Each tool has a gradient used for its icon,
   switches and sliders; the icon is muted while the tool is off. Everything
   else is white at a few opacities over the backdrop.
3. **Motion explains.** Things move to show what changed: rows rise in when a
   window opens, a row's settings come into focus as it opens, a switch knob
   stretches and springs, a number counts, an icon glows and bounces as its
   tool turns on. The only ambient motion is a slow drift of the backdrop glows.

## Tokens

| Group | Tokens |
| --- | --- |
| Surfaces | `Backdrop` (graphite gradient with two brand glows) · `card` (8% white, light edge) · `cardRaised` (12%, open or hovered) · `control` (14%) · `hairline` (8%) · `surface` (opaque, for floating panels) |
| Text | `primary` 96% · `secondary` 74% · `tertiary` 50% · `ink` (on white) |
| Tool colours | `brand` orange to pink · `zoom` blue · `awake` amber to brown · `lock` violet · `light` mint to teal · `keys` pink to magenta |
| Space | 4 · 8 · 12 · 16 · 24 |
| Radius | small 9 (icons) · large 14 (cards) · capsule (controls) |
| Type | `caption` 11 medium · `body` 13 · `bodyStrong` 13 semibold rounded · `title` 15 semibold rounded · `heading` 22 bold rounded |
| Motion | `Theme.motion` snappy 0.3 s for state · 0.15 s for presses · spring for the switch and slider thumb |

## Components

`ToolIcon` · `TintSwitchStyle` · `TintSlider` · `PillButtonStyle` (grey, white
for the main action, tool-coloured while recording) · `CircleButtonStyle` · `PillMenu`
· `card()` / `glass(raised:)` · `Backdrop` · `Entrance` · `RowPressStyle` · `.settle` transition. Looping and travelling motion is off under Reduce Motion.
