# Vinyl Wallpaper

A macOS menu-bar app that turns whatever you're playing in Spotify into your desktop:
the album cover sits in a sleeve on a wooden desk, next to a turntable playing the same
record. **When the music plays, the record actually spins at 33⅓ rpm**, and the tonearm
tracks inward as the song progresses. Pause, and the platter stops where it is and the
arm returns to its rest.

**Time-synced lyrics** appear above the deck, the current line crossfading to the next
in step with the music.

Three backgrounds: a sunlit **Walnut** desk; **Midnight**, a dark room tinted by the
colour of whatever's playing, the way Spotify's now-playing view takes its gradient from
the artwork; **Webs**, a comic-book night of Ben-Day halftone and corner cobwebs; **Blueprint**, the
deck as a technical drawing; **Ambient**, where the cover itself, blurred out, becomes the
whole room; **Noir**, a silver-gelatin photograph of the scene under venetian blinds;
**Terminal**, the scene resolved into monospace glyphs on a phosphor tube; **Marble**,
polished stone and brass — the one light theme; **Stained glass**, a leaded window whose
panes take the album's colours; **Front page**, the scene screened into newsprint with
the album set as a headline; **Classic Mac**, one bit per pixel; and **Synthwave**, a neon
grid.

Everything except the album cover is drawn procedurally — the wood grain, the light
falling through the blinds, the grooves, the chrome on the arm. No image assets.

## Build and run

```sh
./build.sh                            # compiles and assembles VinylWallpaper.app
cp -R VinylWallpaper.app /Applications/
open -a VinylWallpaper
```

Or grab the DMG from [Releases](../../releases) and drag it to Applications.

Requires macOS 13+ and Swift 6 (Xcode command line tools). On first launch macOS asks
for permission to control Spotify — that's how the app reads the current track. If you
miss the prompt, the menu offers a shortcut to **Privacy & Security → Automation**.

## Finding it once it's running

It's a menu-bar app, so there's no Dock icon while it works — look for the ⏺ disc icon
in the menu bar.

**If the disc isn't there, your menu bar is full.** macOS silently hides overflow status
items behind the notch, and tools like Raycast hide them deliberately. So the app also
has a small control window with the same options: **open the app again** from Finder,
Spotlight or the Dock and the panel comes up. It appears by itself on first launch, and
the app takes a temporary Dock icon while it's open so you can switch back to it.

## Controls

Available in both the menu bar and the panel:

| Item | What it does |
| --- | --- |
| **Playing on** | *Vinyl* (turntable), *Cassette deck*, or *Walkman* (portable player with headphones). |
| **Turntable** | *Centred, full size*, small in any of the four corners, or *Hidden*. |
| **Choose my wallpaper…** | Pick any image as the background, then set Background to *My wallpaper*. |
| **Lyric line** | Position (*Automatic*, top, centre, bottom), size, and a font of your own via the standard macOS font panel. |

| Item | What it does |
| --- | --- |
| **Spin the record** | Live desktop layer with the platter turning. Off falls back to a still wallpaper. |
| **Follow the needle** | Sweep the tonearm inward continuously as the track plays, with a lift-and-drop cue on each new record. |
| **Show lyrics** | Time-synced current line above the turntable, with the next line dimmed beneath. |
| **Background** | *Walnut*, *Midnight* (tinted by the album's colour), *Webs* (comic-book night), *Blueprint* (technical drawing), *Ambient* (the blurred cover fills the screen), *Noir* (monochrome, under blinds), *Terminal* (ASCII on a phosphor tube), *Marble* (polished stone and brass, light), *Stained glass* (leaded window), *Front page* (newsprint), *Classic Mac* (1-bit dither), or *Synthwave* (neon grid). |
| **Redraw now** | Force a re-render. |
| **Open at Login** | Register as a login item so it's there after a reboot. |
| **Restore previous wallpaper** | Steps aside and puts your old wallpaper back. Reverses via *Put the record back on*. |
| **Quit** | The still wallpaper stays behind. |

## How it works

Three pieces:

**Reading Spotify** (`SpotifyClient.swift`) — polls every 2s over AppleScript for the
track id, cover URL, play state and position. It checks for a running Spotify process
first, because `tell application "Spotify"` would otherwise launch it.

**Drawing the scene** (`VinylRenderer.swift`) — renders at native backing-store
resolution. The desk is a per-pixel pass: 1D value-noise wood grain, plus diagonal
window-blind shadows that desaturate and cool the wood rather than merely darkening it
(without that, the bars read as more grain). The rest is Core Graphics — grooves as
~130 stroked circles with noisy alpha, chrome lit per-segment along the arm tube so the
highlight runs along its length, and a tonearm whose stylus position is solved as a real
circle-circle intersection, so the needle sweeps the arc a pivoted arm actually traces.

**Themes** (`Theme.swift`) — the dark theme's accent is the dominant *chromatic* family
of the cover, not its average, which on most artwork muddies to grey-brown. Pixels are
hue-bucketed and weighted by saturation × brightness, so a small vivid area beats a large
dull one — which is what the eye picks out too. Near-black and near-grey pixels are
ignored as carrying no usable hue, and the result is nudged into a mid-bright, clearly
saturated range so pale covers still tint the room and blown-out ones don't glare. An
all-black cover has no dominant hue at all and degrades to a cool grey-blue.

The dark desk stays a *surface* rather than a flat gradient: a faint brushed grain and a
vignette are what stop a near-black desktop reading as "monitor off".

**Webs** commits to its own red-and-blue palette rather than sampling the cover, because
the palette *is* the point of it. The surface is a navy field with Ben-Day halftone dots
that grow denser in the lit areas, as they would in print. The cobwebs are real web
geometry — radial spokes with each cross-strand sagging back toward its anchor, since that
catenary droop is the whole difference between a web and a dartboard — with spoke angles
and lengths jittered from a fixed hash, and deliberately unequal corners, because four
matching webs read as wallpaper repeat instead of something spun in the room. It uses no
Marvel artwork: webs, halftone and a comic palette are the whole recipe.

**Stained glass** (`StainedGlass.swift`) quantises the scene into lightness bands and lays
lead wherever the band changes, so the leading follows the real shapes — the grooves become
rings of glass. Getting there took several wrong turns worth recording:

- Banding the wood desk directly turned every grain streak into a boundary, so the "lead"
  came out as scribbles. Glass gets its own smooth, low-frequency desk instead.
- Smoothing the scene hard enough to remove that grain also erased the grooves the rings
  depend on. The disc is drawn with coarse bands for this theme rather than the usual ~130.
- Inheriting the scene's own hues gave mud; assigning a hue per band gave clashes. Neither
  was *designed*. The panes now index a small harmonious jewel palette, rotated toward the
  album's hue so the window still belongs to the record.
- Posterising alone never reads as glass, because glass is defined by a geometric armature
  that no amount of quantising a photograph produces. There's a drawn lattice of mullions
  and transoms on the same overlay layer Noir uses — static, so it doesn't turn with the
  record.
- Objects only became legible once their shading was flattened for this theme: gradients
  and specular sweeps were being sliced into diagonal bands that cut across the plinth and
  disc, so the turntable stopped reading as a turntable.

**Front page** (`FrontPage.swift`) screens the scene into halftone dots on aged stock, with
a masthead and the album as a headline. The screen sits at 45° — the angle used for black
plates because it is least visible to the eye — and dot radius follows the square root of
darkness, since dot *area* is what carries ink coverage. Type is drawn after the screen and
stays crisp, as a press sets it solid. Each layer is screened separately, phased in
*scene* coordinates rather than layer coordinates so the dot grid lines up seamlessly across
backdrop, record and arm instead of restarting at each layer's origin — which means the
record still spins. Its grid does turn with the platter, which no press does, but a dot is
rotationally symmetric so only the grid moves and it reads as a turning dotted texture; a
static record was the worse trade. (Terminal genuinely can't do this — rotated *glyphs*
smear into unreadable marks.) The tonearm keeps the redraw path so its screen stays locked
to the paper. Its desk is near-white — the wood desk screened
to a flat 50% grey and left the black type with nothing to sit against.

**Classic Mac** (`MacBits.swift`) is one bit per pixel with no greys at all — tone comes
entirely from an ordered 4×4 Bayer matrix, as the original did it. Two things make it work.
Its desk is flat 50% grey, which under an ordered dither resolves to an exact checkerboard —
the old desktop pattern, for free, with no special-case code. And pixels are thresholded per
*block* rather than individually, so it reads as an enlarged low-resolution screen; dithering
per pixel at retina density just averages back into smooth grey and the whole point is lost.
The grid is phased in scene coordinates so it lines up across layers, which is what lets the
record keep spinning.

**Synthwave** is a flat neon grid rather than a receding one: the scene looks straight down at
a desk, so a perspective horizon fights it. Grid lines are measured as distance to the nearest
*multiple* of the cell — measuring from cell centres, as the first attempt did, puts the lines
in the gaps and inverts them — and each has a hard core plus a wide halo, which is what makes
a line read as emissive rather than drawn.

**Terminal** (`Terminal.swift`) resolves the whole scene into monospace glyphs. The
per-cell average comes free: drawing the scene into a 150×52 bitmap *is* the box filter.
Midtones are pushed down the ramp deliberately — without that the desk fills every cell and
the frame reads as a wall of text rather than a screen with something on it.

It's the one theme that can't use the spinning record layer: glyphs rotated as a bitmap
smear into unreadable marks, which destroys the only thing the theme is about. So it
composites flat with the tonearm baked in (`Theme.compositesFlat`), and the poll loop
rebuilds the whole scene when the needle moves. That makes each needle step expensive, so
flat themes get 5 steps per side instead of 24 — at 150 columns the difference isn't
visible anyway.

**Marble** (`drawMarbleDesk`) is the only light theme, and the only one that needed the
lyric type inverted: white-on-white would vanish, so `Theme.prefersDarkText` switches it to
dark ink with a light halo. The veining is domain-warped 2D noise — warping the sample
point by a second noise field is what turns concentric blobs into the wandering, branching
lines stone actually has — thresholded near a contour to keep the veins thin, with a few
seams running warm so it doesn't read as concrete.

**Noir** (`Noir.swift`) is a monochrome *photograph* of the scene rather than a restyling
of it: the ordinary scene is drawn, then every layer is toned to silver — an S-curve for
crushed blacks and hot highlights, plus a split tone that warms highlights and cools
shadows, which is what separates a photograph from a greyscale conversion — and then lit.

The lighting is its own pass above the whole scene, and it has to be. Baking hard blind
shadows into the record would make the bars rotate with the platter; baking them into the
backdrop alone would leave them stopping dead at the record's edge. So there's a fourth
layer above the arm and below the lyrics, carrying blind shadows, a tungsten key light,
film grain and the vignette in one translucent sheet. It holds both darkening *and*
brightening in a single normal-blended image — black pixels with alpha in the shadow bars,
warm-white in the lit ones — which is why its values are written premultiplied.

Noir gets its own plain desk rather than reusing the wood: the wood's strong vertical
grain fought the diagonal bars, and two competing directional textures read as curtains.
The lyric line is deliberately *not* toned, since it's the one element that has to stay
legible whatever the lighting is doing.

**Ambient** takes the whole background from the artwork rather than one colour from it.
The blur is a 20×20 downsample sampled bilinearly — far cheaper than a real Gaussian and
indistinguishable once it's stretched across a screen. Three things it needs to be
usable: saturation is pushed back up because averaging washes colour out; highlights are
*compressed* above a luminance ceiling, since a pale cover would otherwise light the room
brightly enough that the dimmed next-lyric loses contrast (compressed rather than clamped,
so bright covers still read as brighter); and a little per-pixel dither, because a 20-cell
wash stretched over 4K bands badly in 8-bit.

**Blueprint** (`Blueprint.swift`) — white line work on Prussian blue: graph grid, sheet
border, dimension lines with arrowheads, dash-dot centre marks, section hatching, leader
callouts, and a title block carrying the album and artist.

It earns its place because the geometry is already real. The stylus position is solved as
a circle–circle intersection, so the drawing shows *both loci* — the arc of the arm's
reach about its pivot, and the current groove circle about the platter — meeting at the
stylus. The 21° headshell offset is annotated where it actually applies. The drawing
states its own working rather than illustrating it.

Unlike the other themes this one replaces the whole scene rather than restyling it, since
line work shares no primitives with the photoreal path (`Theme.drawsAsLineWork`). The
record still spins as its own layer: concentric circles alone would look identical while
turning, so the disc carries degree ticks and a bold index line to make the rotation
legible.

**Lyrics** (`Lyrics.swift`) — fetched from [LRCLIB](https://lrclib.net), a free, key-less
lyrics database that serves timestamped LRC. Exact lookup first; failing that, a search
whose candidates are ranked by *duration proximity* rather than search rank — songs share
titles, and a same-named track of a different length is a different song, so showing its
words would be worse than showing none. Results (including "there are none") are cached
on disk per track, so a replay never refetches.

Polling Spotify every 2s is far too coarse to drive lyrics, so `PlaybackClock` anchors to
a reported position and runs the clock locally, re-anchoring each poll to absorb drift and
seeks. A 4Hz timer then compares the current line index — arithmetic only, no extra
AppleScript calls — and re-renders solely when the line actually changes.

**The Walkman** (`Walkman.swift`) is a third medium: a portable player with the album on the
cassette inside it, chunky transport keys, and retro headphones resting beside it — orange
foam pads, a sprung band, and the lead curling back to the jack. It reuses the tape mechanism
wholesale (`Medium.isTape`), so the same conserved-area spools turn behind its window.

Two things it had to get right. It draws no plinth — a portable player sits straight on the
desk, and leaving the deck's plinth under it looked like a Walkman bolted to a turntable. And
the headphone band is built from an explicit semicircular arc over the span between the cups:
a bowed curve taller than its span reads as a narrow loop, and small cups on a wide thin band
read unmistakably as a pair of sunglasses.

**The cassette** (`Cassette.swift`) is a second medium rather than another theme — the
backgrounds still apply to it, which is the whole reason `finish` exists: every theme's
treatment (screen, glassify, tone) is applied in one place to whatever moving parts the
medium supplied, so adding a medium can't silently bypass a theme.

Blueprint draws its own cassette plate: shell outline, hub teeth, capstan holes and the real
shell dimensions (a Compact Cassette is 100.4 × 63.8 mm), with the current wind diameters
called out on leaders — on a drawing, the tape diameters *are* the progress readout. Its
title block switches to "PLATE 2 — CASSETTE, PLAN" and 4.76 cm/s, the real tape speed.
Terminal bakes the cassette into its glyph composite, as it does the turntable. Its reels are the reason it exists: the supply spool empties
into the take-up spool, so the tape itself shows progress more directly than the tonearm can.
Two details make it convincing. Total tape length is fixed, so the wound *area* is conserved
between the spools and the radii move as square roots — the supply reel shrinks slowly at
first and then quickly. And constant linear tape speed means angular speed goes inversely
with radius, so each reel gets its own rotation duration and a nearly-empty spool visibly
races. The window's glass sits on the overlay layer so its inner shadow falls over the
turning spools.

**The tonearm moves by rotation, not redrawing.** The arm layer's `anchorPoint` is pinned
to the pivot, so animating `transform.rotation.z` sweeps the arm exactly the way a pivoted
arm actually moves. This is correct rather than approximate: `stylusPoint` solves for a
point that is simultaneously `radius` from the platter centre and `L` from the pivot, so
the stylus is *always* `L` from the pivot and rotation about it is a rigid transform that
maps one groove position onto another. The bitmap is therefore drawn once per scene, at a
reference pose, and every position after that is free.

Each poll aims the arm slightly *ahead* of the music and animates over that interval, so it
glides continuously instead of stepping once every two seconds — the same anchor-and-
interpolate trick the lyrics use. A track change plays a keyframed cue: out to the rest,
a beat's pause, then in and down onto the first groove. A side sweeps about 26°, and the
rest position is a further 9° out; small enough that the arm's baked drop shadow rotating
with it doesn't read as wrong.

Two themes opt out via `Theme.armRotates`. Blueprint's construction arcs include a circle
centred on the *platter* whose radius changes with progress, so rotating the layer would
drag that circle around with it; Terminal has no arm layer at all.

**Putting it on screen** (`DesktopStage.swift`) — a borderless window pinned at
`kCGDesktopWindowLevel`, below your icons and every app window, hosting four
CALayers: a static backdrop, the record, the tonearm, and the lyric line. The record layer gets an
infinite `transform.rotation.z` animation, so the spin runs on the render server at
**0% app CPU**. Play/pause freezes and resumes the layer's own clock, which is why the
platter holds its angle instead of snapping back to zero.

Lyric swaps use a `CATransition`, not a property animation: `contents` holds a CGImage,
which can't be interpolated, so animating the property suppresses the layer instead of
fading it.

The desktop picture itself is also set to a still frame of the same scene
(`Wallpaper.swift`), so the album is still there if you quit the app or before the
window comes up. That still frame is *composited from the three layers already rendered*
rather than drawn again — re-running `render` would repeat the per-pixel desk pass, which
dominates the cost of the whole scene. Flattening three finished layers takes ~6ms
against ~260ms for a full redraw, roughly halving the work per track change.

All layer frames are snapped to whole pixels. A fractional frame makes every blit
resample, which visibly softened the grooves both in the still frame and on the live
layer; aligning them took the difference between the two paths from ~190k channels down
to 6 pixels. Your original wallpaper is recorded once, on first launch, and restored
on request.

## Notes

- Spotify's CDN only exposes a 640px cover, so the big sleeve is upscaled from that.
- Cached wallpaper frames are pruned for displays that are no longer attached, and the
  cover cache is capped at 24 MB (oldest evicted first).
- Not every track has synced lyrics, and instrumentals correctly have none — the line
  simply doesn't appear. Blank LRC lines are preserved, so the display clears during
  instrumental breaks instead of holding a stale line.
- Multi-display works: each screen gets its own stage, rendered at its own resolution,
  and re-laid-out when you plug or unplug something.
- Ad-hoc signed, so the Automation permission is tied to the current build's signature —
  rebuilding or moving the app may prompt again.

## Iterating on the artwork

Render a frame to a PNG without touching the desktop:

```sh
./.build/release/VinylWallpaper --preview <cover-url-or-path> out.png 3024 1964 0.25
#                                                                     w    h    progress
./.build/release/VinylWallpaper --preview cover.jpg out.png 3024 1964 parked

# Two trailing args composite a lyric line and the following line, for checking type:
./.build/release/VinylWallpaper --preview cover.jpg out.png 3024 1890 0.3 "current line" "next line"
```

The app icon is drawn by the same code — `build.sh` runs the binary's `--iconset` mode
and pipes the result through `iconutil`, so there are no image assets in the repo at all.

`VINYL_DEBUG=1` traces the poll/render loop on stderr.
