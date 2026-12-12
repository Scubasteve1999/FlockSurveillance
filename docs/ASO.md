# App Store Optimization — Flock Surveillance v1.8

**Live listing:** [Flock Surveillance: ALPR Map](https://apps.apple.com/us/app/flock-surveillance-alpr-map/id6789356933) · Apple ID `6789356933`

**Positioning:** DeFlock owns “see cameras + report.” Flock Surveillance owns **“how mapped is this road right now, while I’m driving.”** Map, Sharing Network, and Sensor Atlas are infrastructure — not the lead story.

**Framed screenshots:** Figma is the source of truth (SpotterCast pattern). See [Screenshot storyboard](#screenshot-storyboard-69-set-in-order). Python [`Scripts/frame_aso_screenshots.py`](../Scripts/frame_aso_screenshots.py) is legacy/backup only.

---

## Title & subtitle

| Field | Recommendation | Notes |
|---|---|---|
| Name (30 chars) | `Flock Surveillance: ALPR Map` | Brand + highest-value keyword in the name |
| Subtitle (30 chars) | `How mapped is this road?` | Drive-leaning; keeps mapped-pin language from Place Score / share cards |

## Keyword field (100 chars)

```
alpr,license plate reader,flock,camera pins,surveillance,privacy,deflock,route,lpr,foia,osm,drive
```

Notes:
- Don't repeat words already in the title/subtitle (Apple indexes those separately).
- No "speed camera" or "tracker": the app maps ALPR pins, not speed enforcement, and does not track anyone.
- "map" is already in the name, so Apple combines it with keywords ("alpr map", "camera pins map").
  "license plate reader" + "map" covers "license plate reader map".
- Revisit quarterly with App Store Connect search-terms data.

## Promotional text (170 chars, editable without review)

> NEW: Drive Mode + Live Activity — how mapped is this road while you drive. Mapped OSM pins only. Not plate reads. No Flock vendor APIs.

## Description opener (first 3 lines matter most)

> How mapped is this road right now? Start Drive Mode for a live countdown HUD and Lock Screen Live Activity near mapped ALPR pins — then compare Home ↔ Work routes by mapped pin exposure, or grade your block with Place Score.
>
> Built on OpenStreetMap community data (the same public dataset as DeFlock) plus a DeFlock Dane FOIA snapshot. Differentiation is the drive: route exposure, pin-zone alerts, and Live Activity — not a bigger map. No accounts. No tracking. Your precise location stays on your device; only a rough ~10 km area is requested from public OpenStreetMap servers.

Then feature bullets in this order: Drive Mode, Fewest Pins Drive, Pin-zone alerts, Place Score, AR, Map + FOV, Sharing Network, reporting/widgets.

## App Store Connect paste pack

Copy these into App Store Connect → app version → App Information / Previews and Screenshots.

### Name (30)

```
Flock Surveillance: ALPR Map
```

### Subtitle (30)

```
How mapped is this road?
```

### Keywords (100)

```
alpr,license plate reader,flock,camera pins,surveillance,privacy,deflock,route,lpr,foia,osm,drive
```

### Promotional Text (170)

```
NEW: Drive Mode + Live Activity — how mapped is this road while you drive. Mapped OSM pins only. Not plate reads. No Flock vendor APIs.
```

### Description (full)

```
How mapped is this road right now? Start Drive Mode for a live countdown HUD and Lock Screen Live Activity near mapped ALPR pins — then compare Home ↔ Work routes by mapped pin exposure, or grade your block with Place Score.

Built on OpenStreetMap community data (the same public dataset as DeFlock) plus a DeFlock Dane FOIA snapshot. Differentiation is the drive: route exposure, pin-zone alerts, and Live Activity — not a bigger map. No accounts. No tracking. Your precise location stays on your device; only a rough ~10 km area is requested from public OpenStreetMap servers.

• Drive Mode — live countdown HUD + Lock Screen / Dynamic Island Live Activity while you drive
• Fewest Pins Drive Home ↔ Work — compare routes by mapped pin exposure; share a drive report
• Pin-zone alerts — optional geofenced alerts when your phone is near mapped OSM pins (not plate reads)
• Instant Place Score — grade your block in seconds; share Instagram-ready cards
• AR Camera Sight — overlay mapped ALPR locations on the street (not a live feed)
• Map + FOV cones — clusters, Flock filter, Coverage Confidence, optional approach haptics
• Sharing Network — FOIA hub-and-spoke partners from public records; search any agency beyond the map sample
• Community reporting — flag unmapped cameras as anonymous OSM notes
• City rankings, widgets, and Siri Shortcuts

Not affiliated with Flock Safety. Civic transparency mapping — not a radar detector.
```

### What's New (this release — 1.9.8)

```
• Store screenshots now lead with “How mapped is this road?”
• Sharing Network: Mid-South sample of organizations listed as sharing with (portal) — not full reach (bundled snapshot; incomplete by nature; not live vendor data)
• Map opens smoother. Traffic-cam and entrance data load off the main thread
• Gold traffic pins stay nearest-first without extra work while you pan
• Same honesty: phone near mapped OSM pins — not plate reads
```

## Screenshot capture checklist

Capture order matches the storyboard below. Prefer **iPhone 16 Pro Max / 6.9"** simulator for full-res raw PNGs (`xcrun simctl io <udid> screenshot` — do **not** use downscaled MCP screenshots for ASC). Dark appearance. Location near a dense mapped metro (e.g. Madison WI) for map/radar frames.

| # | Stem | Screen | How to get there | Caption | Notes |
|---|------|--------|------------------|---------|-------|
| 1 | `01-drive-mode` | Drive Mode HUD | Route → directions → Start Drive | How mapped is this road | Sim OK for HUD; **device** for Dynamic Island composite |
| 2 | `02-safest-drive` | Fewest Pins Drive / route compare | Route → Home↔Work | Pick the quieter route | Show alternatives card if available |
| 3 | `03-radar-hud` | Map HUD / pin zone | Map tab after successful fetch | Near mapped pins — honest | Wait until instrument shows Fetched |
| 4 | `04-place-score` | Place Score dial | Map → How Mapped? / Place Score | Your block, graded | Settled score after covering fetch |
| 5 | `05-share-card` | Place Score share PNG | Share from Place Score → save image | Share your mapped pins | Prefer `ShareCardRenderer` output |
| 6 | `06-map-fov` | Map + FOV | Map, Flock filter off, FOV cones visible | See every mapped camera | Zoom so several cones read |
| 7 | `07-ar-camera` | AR Camera Sight | Map → AR | Point at the street | **Physical device outdoors**; do not fake |
| 8 | `08-sharing-network` | Sharing Network | Map → Sharing Network; pick **Waunakee** | See who they share with | Offline OK (bundled FOIA) |

**Raw path:** `docs/aso-captures/raw/<stem>.png`  
**Figma export path:** `docs/aso-captures/figma-export/<stem>.png` (1320×2868)

**Skip / defer:** CarPlay until entitlement ships.

### Legacy draft captures

Older low-res JPEGs and pre-reorder raw PNGs may still exist under [`docs/aso-captures/`](aso-captures/). Remap or re-shoot to the stems above before uploading to Figma. Not ASC-ready until Figma-framed.

## Screenshot storyboard (6.9" set, in order)

Marketing frames are composed in Figma: [Flock Surveillance App Store Screenshots](https://www.figma.com/design/rJp6KGfLHbxRHWyHvSExrC). Canvas **1320×2868**. Brand **FLOCK SURVEILLANCE**, background `#0F1217`, headlines `#F26B47`.

1. **Drive Mode HUD** — `01-drive-mode` — "How mapped is this road"
2. **Fewest Pins Drive / route compare** — `02-safest-drive` — "Pick the quieter route"
3. **Map HUD / pin zone** — `03-radar-hud` — "Near mapped pins — honest"
4. **Place Score dial** — `04-place-score` — "Your block, graded"
5. **Place Score share card** — `05-share-card` — "Share your mapped pins"
6. **Map + FOV cones** — `06-map-fov` — "See every mapped camera"
7. **AR Camera Sight** — `07-ar-camera` — "Point at the street"
8. **Sharing Network (Waunakee)** — `08-sharing-network` — "See who they share with"

Export PNG @1x from Figma into `docs/aso-captures/figma-export/`. Upload those to App Store Connect (6.9" iPhone slot).

## Privacy nutrition label (App Store Connect answers)

Paste / select these in **App Store Connect → App Privacy**.

| ASC question | Answer |
|---|---|
| Data types collected | **Coarse Location** only — Not linked to identity, not used for tracking, purpose **App Functionality**. Matches `PrivacyInfo.xcprivacy`. No developer analytics, accounts, or developer-operated servers |
| Location | **Precise location stays on device.** Powers map, Drive Mode, and optional geofenced proximity alerts. Overpass receives only a rough ~10 km area (bbox snapped to a fixed 0.1° grid, never centered on the user). Never transmitted to the developer |
| Camera | Used **on device only** for AR Camera Sight overlay. Video is **not** recorded or uploaded |
| Product interaction / diagnostics / identifiers | Not collected by the developer |
| Third-party / network | (1) **Overpass / OpenStreetMap:** coarse bounding-box queries only (snapped to a 0.1° grid); no user identifiers. (2) **Optional:** when the user opens a Sensor Atlas traffic-cam detail, a public traveler still may load from allowlisted WisDOT hosts (`content.dot.wi.gov`, `www.dot.wi.gov`). Device IP reaches that host. Not ALPR, not Flock, not developer-collected |

Do **not** claim “no network.” Do **not** select “Data Not Collected” — the manifest declares Coarse Location. Feature the precise-location-stays-on-device / no-developer-tracking story in the description.

If Apple’s questionnaire forces a choice because of WisDOT image loads, disclose under the closest “browsing” / third-party content category and keep the review notes explicit that loads are user-initiated, allowlisted, and not ALPR feeds.

## Review-prompt strategy (implemented in code)

- Trigger: 3+ high-signal events (completed drive, shared Place Score)
- Guard: max one prompt per 30 days (`ReviewPrompter.swift`); Apple caps at 3/year

## Category & age

- Primary: Navigation. Secondary: Utilities.
- Age 4+. Not a radar-detector (those get rejected); position as civic-transparency mapping in the review notes.

## App Review notes (paste into the review-notes field)

> Flock Surveillance helps drivers understand mapped ALPR exposure on the road: Drive Mode HUD, Live Activity, and route comparison use community-documented camera locations from OpenStreetMap (the same public dataset as deflock.me). Alerts and Live Activity mean the phone is near a mapped OSM pin — not that a plate was read. Sharing Network shows agency-to-agency sharing links from a public FOIA snapshot (DeFlock Dane / Wisconsin hubs) bundled on-device — not live vendor data and not which cameras feed which agency. Optional Sensor Atlas layer shows municipal WisDOT traffic CCTV locations (Madison/Milwaukee inventory snapshot). Those pins are not ALPR and do not feed proximity alerts. Opening a traffic-cam detail may load a public traveler still from WisDOT hosts only (allowlisted); these are not live Flock/ALPR feeds and are not recorded by the app. Civic transparency tool: it does not detect police, defeat enforcement, or use any ALPR vendor's private APIs. AR Camera Sight overlays mapped OSM ALPR locations on the device camera for awareness only — it does not show live camera feeds or record video. Background location powers optional proximity notifications. Precise location stays on the device; to load pins, the app requests only a rough ~10 km grid area from public OpenStreetMap Overpass servers, never the exact position, and nothing goes to developer servers.
