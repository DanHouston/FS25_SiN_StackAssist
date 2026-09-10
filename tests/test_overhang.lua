dofile("scripts/StackAssistConfig.lua")
dofile("scripts/StackAssistVolume.lua")
dofile("scripts/StackAssistPlacement.lua")

local function near(a, b) assert(math.abs(a-b) < 0.000001, tostring(a).." ~= "..tostring(b)) end
local packing = StackAssist.placement.getCrossLayout
local n, gap, span = packing(2.65, 0.9, 0.005, true)
assert(n == 3); near(gap, 0.005); near((span-2.65)/2, 0.03)
assert(packing(2.65, 0.9, 0.005, false) == 2)
assert(packing(2.65, 1.8, 0.005, true) == 1) -- 26.5% overhang: refuse
assert(packing(2.7, 1.25, 0.005, true) == 2) -- no useful extra column
assert(packing(2.51, 1, 0.005, true) == 3) -- exact 25% boundary
assert(packing(2.499, 1, 0.005, true) == 2)
n, gap, span = packing(2.7, 1.8, 0.005, true)
assert(n == 2); near(gap, 0); near((span-2.7)/2, 0.45)
n, gap = packing(2.509, 1, 0.005, true)
assert(n == 3); near(gap, 0.0045)
assert(packing(0.7, 1, 0.005, true) == 0) -- do not fit oversized single items
n, gap, span = packing(2.7, 0.9, 0.005, true)
assert(n == 3); near(span, 2.7) -- preserve exact fit without extra overhang

local volume = { root = 1, minX = -1.325, maxX = 1.325, minZ = -3, maxZ = 3, floorY = 0, maxY = 3 }
local layout = { widthAxis = "x", lengthAxis = "z", frontSign = 1 }
local trailer = { configFileName = "mods/test.xml", spec_stackAssist = { slotAssignments = {} } }
local category, obstruction = "LOWLOADERS", nil
g_storeManager = { getItemByXMLFilename = function() return { categoryName = category } end }
CollisionFlag = { VEHICLE = 1, DYNAMIC_OBJECT = 2 }
localToWorld = function(_, x,y,z) return x,y,z end
localDirectionToWorld = localToWorld
getWorldRotation = function() return 0,0,0 end
localRotationToWorld = localToWorld
worldToLocal = localToWorld
local foreignObject = {}
g_currentMission = { getNodeObject = function(_, node) if node == 7 then return trailer elseif node == 8 then return foreignObject end end }
getParent = function() return 0 end
StackAssist.placement.getSurfaceHeight = function() return 0 end
raycastAll = function(x,y,z,dx,dy,dz,distance,callback,target)
    -- Every ray first encounters loading equipment, then any trailer structure.
    assert(target[callback](target, 8, x,y,z) == true)
    if obstruction == "roof" and dy > 0 or obstruction == "wall" and dy == 0 then target[callback](target, 7, x,y,z) end
    if obstruction == "unresolved" then target[callback](target, 99, x,y,z) end
end
assert(StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = "roof"; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = "wall"; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = "unresolved"; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = nil; category = "TRAILERS"; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
category = "LOWLOADERS"; trailer.spec_cover = {}; assert(StackAssist.volume.isOpenDeck(trailer, volume, layout))
trailer.spec_cover = { hasCovers=false, covers={} }; assert(StackAssist.volume.isOpenDeck(trailer, volume, layout))
trailer.spec_cover = { hasCovers=true, covers={{}}, state=1 }; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
trailer.spec_cover = { covers={{}}, state=0 }; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
trailer.spec_cover = nil
StackAssist.config.openDeckOverrides["mods/test.xml"] = false
assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
StackAssist.config.openDeckOverrides["mods/test.xml"] = true
category = "UNKNOWN"; assert(StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = "roof"; assert(not StackAssist.volume.isOpenDeck(trailer, volume, layout))
obstruction = nil

StackAssist.volume.ensure = function() return volume end
StackAssist.util = { getTrailerLayout = function() return layout end }
StackAssist.debug = { print = function() end }
local cargo = {}
StackAssist.detection = { collectCargoInVolume = function() return cargo end }
local function item() return { object = {}, size = { x=0.9,y=1,z=1.3 } } end
local items = { item(),item(),item() }
local plan = assert(StackAssist.placement.createPlan(trailer, items))
near(plan[1].slot.x, -0.905); near(plan[2].slot.x, 0); near(plan[3].slot.x, 0.905)
near(plan[1].slot.z, plan[3].slot.z)
local originalGrid = trailer.spec_stackAssist.gridSlots
local entry = plan[1]
trailer.spec_stackAssist.slotAssignments[entry.item.object] = { slotIndex=entry.slotIndex,position=entry.slot,size=entry.size }
cargo = { { object=entry.item.object,position=entry.slot,size=entry.size } }
StackAssist.config.openDeckOverrides["mods/test.xml"] = false
local nextPlan = assert(StackAssist.placement.createPlan(trailer, {item()}))
assert(trailer.spec_stackAssist.gridSlots == originalGrid)
near(nextPlan[1].slot.x, 0); assert(nextPlan[1].slotIndex == 2)
print("Overhang tests passed: limits, exclusions, overrides, centering, fixed-grid reuse")
