StackAssist = StackAssist or {}
StackAssist.config = {
    sideReach = 3.0,
    sideTolerance = 0.9,
    stackPlanarTolerance = 0.45,
    stackMinimumOverlap = 0.15,
    stackMinimumRise = 0.15,
    stackVerticalTolerance = 0.12,
    transferCooldownMs = 100,
    -- Packing needs to be snug enough to use nominal three-pallet decks, but
    -- retain a tiny separation so restored rigid bodies do not continuously
    -- collide and push one another apart.
    placementGap = 0.005,
    maxSideOverhangFraction = 0.25,
    -- Exact configFileName, lowercase with forward slashes. true identifies
    -- an open-deck model; false disables overhang. Geometry checks still apply.
    openDeckOverrides = {},
    openDeckCategories = { LOWLOADERS = true, BALETRAILERS = true },
    maxStackItems = 8,
    autoCheckIntervalMs = 100,
    -- Automatic transfers begin only after the forked group has actually
    -- been lifted above deck level. This prevents a fork merely sliding under
    -- ground pallets from triggering a load.
    minimumLiftClearance = 0.05,
    requireLiftBeforeAutoLoad = true,
    sourceCaptureDistance = 3.25,
    enabledByDefault = true,
    volumeInset = 0.01,
    minimumVolumeHeight = 1.4,
    deckProbeClearance = 1.5,
    debugMode = false
}
