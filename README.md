# FS25 SiN Stack Assist

FS25 SiN Stack Assist is a focused stacking helper, not a generic autoload mod. It transfers a stack that is already being carried by a manual implement into a stopped tension-belt trailer from either long side.

In the shop configurator, compatible trailers show a green wireframe: the read-only Stack Assist loading volume inferred from their tension-belt anchors. It is a preview only—there are no shop editing controls.

## How it works

1. Carry a pallet/bale stack with a fork or another implement. The bottom item must be mounted to the active vehicle/implement chain; vertically touching cargo above it is included even when only the bottom item is mounted.
2. Stop next to either side of a compatible tension-belt trailer.
3. Make the trailer active. It is armed by default. Lift the carried stack at least 5 cm above the loading-volume floor beside the trailer to transfer it, with no settling delay or requirement to stop the forklift. Sliding forks underneath ground cargo does not satisfy this check. Use **Left Shift + S** to enable/disable it.
4. Use **Left Ctrl + Left Shift + S** to request a transfer immediately, or **Left Ctrl + Left Shift + D** to toggle diagnostic logging. Stack Assist releases the source and any items vertically aligned on top of it, then places them bottom-to-top inside the trailer. Secure the load with the normal tension belts.

## Deliberate limits

- Only trailer types with both the base `Trailer` and `TensionBelts` specializations receive Stack Assist.
- No rear loading, ground pickup, automatic collection, unloading, content filtering, or general autoload behavior.
- An item must originate on the active implement chain; loose cargo beside the trailer is ignored.
- The trailer must be stopped. Automatic loading checks stack clearance every 100 ms; the immediate-transfer shortcut bypasses the lift check. When one mounted pallet enters the side zone, the carried group is considered together, including mounted pallets already over the deck.
- Multiplayer transfer runs on the server so the object physics state remains authoritative.

## Notes for testing

Use standard pallets or bales first. The implementation uses an object's supplied dimensions where available and a conservative fallback for unusual modded cargo. A trailer must expose usable width/length dimensions for precise placement; typical tension-belt trailers do.

With debug enabled, the last trailer made active displays its green stacking volume plus yellow (left) and cyan (right) side-detection volumes. That trailer remains the armed target while you leave the towing vehicle and operate the forklift.

Approaching one enabled trailer with mounted cargo automatically selects it as the target, including after loading a save or leaving another trailer. Entering the truck or toggling Stack Assist is unnecessary. The current selection takes priority while cargo remains beside it, including when disabled. If multiple new trailer loading zones overlap, select the intended trailer from its towing vehicle.

Placement fills rows from the trailer's attacher-joint end (front) toward the rear. Existing cargo inside the green volume reserves its occupied slots; Stack Assist refuses a transfer when the carried stack cannot fit without overlap.

Round bales are placed on a flat circular end. Their diameter determines row/lane spacing and their width determines layer height, regardless of their carried orientation. Start with an empty grid when changing cargo sizes.

Open decks can gain one extra column when equal overhang on each side is at most 25% of the outer item's width, including the normal gaps between items. The wider row is centered; no overhang is added unless it gains a column. The choice is made on an empty deck and the grid stays fixed while loaded.

Automatic open-deck identification requires the `LOWLOADERS` or `BALETRAILERS` store category, no configured cover, confirmed deck support, and clear sampled roof/side collision probes. An empty cover specialization does not disqualify a trailer; an actual cover does, whether open or closed. Unknown categories and enclosed trailers retain the normal width limit. Collision sampling is conservative but cannot identify every unusual mod or movable configuration.

The gap between columns shrinks only as needed to meet the overhang limit, down to zero for exact fits: two 1.80 m bales on a 2.70 m deck overhang by exactly 0.45 m per side.

Structural probes ignore hits owned by cargo, implements and other vehicles, continuing through them to check for trailer walls or roofs. Unresolved collision owners still block eligibility. Obstruction diagnostics include the hit node and its trailer-local coordinates.

For unusual models, set `openDeckOverrides` in `scripts/StackAssistConfig.lua`, keyed by the exact `configFileName` converted to lowercase with forward slashes: `["mods/example/trailer.xml"] = true` identifies an open-deck model; `false` disables overhang. An identifying override still requires clear physical probes. Reload and start with an empty deck after changing an override. Debug logs report the eligibility reason, column count and overhang per side.

Development checks: `tests/run_lua_tests.py` uses the local Lupa runtime in `.test-tools` to execute the overhang regression tests. Exclude `tests` and `.test-tools` from the packaged game mod; they are not runtime dependencies.

The placement grid stays fixed while assigned cargo remains aboard. At a deck step, the initial grid searches in 1 cm increments for the next fully supported row, then continues at normal pallet spacing. Later transfers do not move or renumber the grid around existing cargo.

Deck probes start up to 1.5 m above the lowest belt-anchor height, inside the loading volume. This accounts for anchors below the lower collision deck as well as the raised flatbed section. A row requires a confirmed deck hit; missing support is rejected. Every layer must remain below the loading volume's fixed upper limit.
