-- Show Direction
-- One toolbar button opens a panel (RigEdit-style). Axes, flip, and collision
-- tools live in that UI instead of filling the plugin toolbar.
-- Live-refreshes on selection change and on tracked part movement.
-- Flip Front flips facing (back becomes front) without rotating the mesh:
-- Models use WorldPivot; BaseParts use PivotOffset.

local Selection = game:GetService("Selection")
local CoreGui = game:GetService("CoreGui")
local ChangeHistoryService = game:GetService("ChangeHistoryService")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "ShowFrontDirection_Arrows"
local TOAST_NAME = "ShowFrontDirection_Toast"
local PANEL_NAME = "ShowFrontDirection_Panel"
local MAX_REFS = 12
local REDRAW_INTERVAL = 1 / 30

-- Axis sticks are measured per axis: each one runs from the origin to just
-- past the edge of the selection along its own direction, so a long ship gets
-- a long FRONT stick but a short UP stick. AXIS_OVERHANG_* controls how far
-- past the edge it pokes out. Thickness follows the longest stick, otherwise a
-- 200-stud model would end up with a hairline stick.
local AXIS_OVERHANG_RATIO = 0.15
local AXIS_OVERHANG_MIN = 1.5
local AXIS_MIN_LENGTH = 3
local AXIS_THICKNESS_RATIO = 0.02
local AXIS_MIN_THICKNESS = 0.1
local AXIS_TIP_RATIO = 3

local NAVY = Color3.fromRGB(27, 38, 62)
local TOAST_BG = Color3.fromRGB(250, 248, 242)
local TOAST_TEXT = Color3.fromRGB(30, 36, 48)

-- Axis badge palette. The pill keeps text legible over bright sky / water,
-- the coloured rim ties each badge to its axis, and the part name is kept
-- neutral so only the axis information carries colour.
local BADGE_BG = Color3.fromRGB(22, 28, 44)
local BADGE_NAME = Color3.fromRGB(176, 186, 206)
local BADGE_META = Color3.fromRGB(132, 142, 164)
local BADGE_WARN = Color3.fromRGB(245, 185, 66)

-- Verified to render in Roblox (monochrome, so TextColor3 / rich text tints them).
local AXIS_GLYPH = {
	FRONT = "\u{25CF}", -- ●
	RIGHT = "\u{25B6}", -- ▶
	UP = "\u{25B2}", -- ▲
}

local function toHex(c)
	return string.format(
		"#%02X%02X%02X",
		math.floor(c.R * 255 + 0.5),
		math.floor(c.G * 255 + 0.5),
		math.floor(c.B * 255 + 0.5)
	)
end

local function escapeRich(s)
	s = string.gsub(s, "&", "&amp;")
	s = string.gsub(s, "<", "&lt;")
	s = string.gsub(s, ">", "&gt;")
	return s
end

-- Axis colours match the toolbar icons: FRONT green, RIGHT red, UP blue.
local AXIS = {
	{
		key = "FRONT",
		color = Color3.fromRGB(64, 196, 99),
		vector = function(cf)
			return cf.LookVector
		end,
	},
	{
		key = "RIGHT",
		color = Color3.fromRGB(240, 62, 62),
		vector = function(cf)
			return cf.RightVector
		end,
	},
	{
		key = "UP",
		color = Color3.fromRGB(52, 148, 240),
		vector = function(cf)
			return cf.UpVector
		end,
	},
}

-- Palette used only to tell multiple selected parts apart (multi-select).
-- Deliberately avoids the three axis colours so parts never clash with an axis.
local PART_COLORS = {
	Color3.fromRGB(255, 200, 60),
	Color3.fromRGB(200, 120, 255),
	Color3.fromRGB(255, 150, 60),
	Color3.fromRGB(255, 120, 180),
	Color3.fromRGB(235, 235, 235),
}

local PANEL_BG = Color3.fromRGB(245, 245, 245)
local PANEL_INK = Color3.fromRGB(35, 38, 46)
local PANEL_MUTED = Color3.fromRGB(110, 118, 132)
local BTN_BG = Color3.fromRGB(255, 255, 255)
local BTN_BORDER = Color3.fromRGB(210, 214, 222)
local TOGGLE_ON = Color3.fromRGB(64, 196, 99)
local TOGGLE_OFF = Color3.fromRGB(180, 186, 196)

local ICON_SHOW = "rbxassetid://138765309367625"
local ICON_CLEAR = "rbxassetid://140229921008967"
local ICON_FLIP = "rbxassetid://123677287853400"
local ICON_COLLISION = "rbxassetid://91280463633162"

local toolbar = plugin:CreateToolbar("Direction")
local openButton = toolbar:CreateButton(
	"Direction Panel",
	"Open the Show Front Direction panel.",
	ICON_SHOW,
	"Direction"
)
openButton.ClickableWhenViewportHidden = true

local liveEnabled = false
local selectionConn = nil
local heartbeatConn = nil
local trackedConns = {}
local currentRefs = {}
local currentFallbacks = {}
local currentSources = {}
local lastRefs = {}
local lastFallbacks = {}
local lastSources = {}
local lastDrawClock = 0
local toastToken = 0
local arrowFolder = nil
local axisEntries = {}
local collisionVizOwned = false
local collisionVizSaved = nil
local collisionToggleOn = false
local panelGui = nil
local collisionToggleButton = nil
local update

-- Studio Physics setting: orange collision hulls vs visual mesh.
local function setCollisionViz(enabled)
	local ok, physics = pcall(function()
		return settings().Physics
	end)
	if not ok or not physics then
		return false
	end
	local readOk, current = pcall(function()
		return physics.ShowDecompositionGeometry
	end)
	if not readOk then
		return false
	end
	if enabled then
		if not collisionVizOwned then
			collisionVizSaved = current == true
			collisionVizOwned = true
		end
		pcall(function()
			physics.ShowDecompositionGeometry = true
		end)
		collisionToggleOn = true
		return true
	end
	if collisionVizOwned then
		pcall(function()
			physics.ShowDecompositionGeometry = collisionVizSaved == true
		end)
		collisionVizOwned = false
		collisionVizSaved = nil
	end
	collisionToggleOn = false
	return true
end

local function refreshCollisionToggle()
	if not collisionToggleButton then
		return
	end
	collisionToggleButton.BackgroundColor3 = collisionToggleOn and TOGGLE_ON or BTN_BG
	local label = collisionToggleButton:FindFirstChild("Content")
		and collisionToggleButton.Content:FindFirstChild("Label")
	if label and label:IsA("TextLabel") then
		label.Text = collisionToggleOn and "Collision Mesh  ON" or "Collision Mesh  OFF"
		label.TextColor3 = collisionToggleOn and Color3.new(1, 1, 1) or PANEL_INK
	end
end

-- Bottom-centre hint, styled like the in-game prompt box.
local function toast(text, seconds)
	seconds = seconds or 2.6
	toastToken += 1
	local myToken = toastToken

	local old = CoreGui:FindFirstChild(TOAST_NAME)
	if old then
		old:Destroy()
	end

	local screen = Instance.new("ScreenGui")
	screen.Name = TOAST_NAME
	screen.IgnoreGuiInset = true
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 10000
	screen.Parent = CoreGui

	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = UDim2.new(0.5, 0, 1, -36)
	frame.Size = UDim2.fromOffset(0, 0)
	frame.AutomaticSize = Enum.AutomaticSize.XY
	frame.BackgroundColor3 = TOAST_BG
	frame.BorderSizePixel = 0
	frame.Parent = screen

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = frame

	local stroke = Instance.new("UIStroke")
	stroke.Color = NAVY
	stroke.Thickness = 2
	stroke.Parent = frame

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 18)
	padding.PaddingRight = UDim.new(0, 18)
	padding.PaddingTop = UDim.new(0, 9)
	padding.PaddingBottom = UDim.new(0, 9)
	padding.Parent = frame

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromOffset(0, 0)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 15
	label.TextColor3 = TOAST_TEXT
	label.Text = text
	label.Parent = frame

	task.delay(seconds, function()
		if toastToken == myToken and screen.Parent then
			screen:Destroy()
		end
	end)
end

local function clearArrows()
	local old = CoreGui:FindFirstChild(FOLDER_NAME)
	if old then
		old:Destroy()
	end
	local world = workspace:FindFirstChild(FOLDER_NAME)
	if world then
		world:Destroy()
	end
	arrowFolder = nil
	axisEntries = {}
end

local function clearToast()
	toastToken += 1
	local old = CoreGui:FindFirstChild(TOAST_NAME)
	if old then
		old:Destroy()
	end
end

-- Resolve one selected item to a single reference part.
-- Returns (part, usedFallback). Services such as Workspace are ignored.
local function pickReference(item)
	if typeof(item) ~= "Instance" then
		return nil, false
	end
	if item:IsA("ServiceProvider") or item == workspace then
		return nil, false
	end
	if item:IsA("BasePart") then
		return item, false
	end
	if item:IsA("Model") then
		local primary = item.PrimaryPart
		if primary and primary:IsA("BasePart") then
			return primary, false
		end
		-- No PrimaryPart: fall back to the largest BasePart by volume.
		local best, bestVolume = nil, -1
		for _, descendant in ipairs(item:GetDescendants()) do
			if descendant:IsA("BasePart") then
				local size = descendant.Size
				local volume = size.X * size.Y * size.Z
				if volume > bestVolume then
					best, bestVolume = descendant, volume
				end
			end
		end
		return best, best ~= nil
	end
	return nil, false
end

-- How far the selection reaches from the reference part's origin along each
-- axis direction. Measured per axis by projecting every BasePart box, so a
-- long ship gets a long FRONT stick but only a short UP stick. Returns one
-- reach value per entry of `axisDirs`.
-- Facing / origin for visualization: prefer the selected Model pivot so we do
-- not inherit a child part's edited PivotOffset translation (which can put the
-- axis cross in front of / below the mesh).
local function resolvePivot(source, ref)
	if typeof(source) == "Instance" and source:IsA("Model") then
		return source:GetPivot()
	end
	if typeof(ref) == "Instance" and ref:IsA("BasePart") then
		return ref:GetPivot()
	end
	if typeof(source) == "Instance" and source:IsA("BasePart") then
		return source:GetPivot()
	end
	return CFrame.new()
end

local function measureReach(item, ref, axisDirs)
	local reach = {}
	for index in ipairs(axisDirs) do
		reach[index] = 0
	end

	local origin = resolvePivot(item, ref).Position
	local function consider(part)
		local cf = part.CFrame
		local half = part.Size * 0.5
		local right, up, look = cf.RightVector, cf.UpVector, cf.LookVector
		local offset = cf.Position - origin
		for index, dir in ipairs(axisDirs) do
			local projected = offset:Dot(dir)
				+ math.abs(right:Dot(dir)) * half.X
				+ math.abs(up:Dot(dir)) * half.Y
				+ math.abs(look:Dot(dir)) * half.Z
			if projected > reach[index] then
				reach[index] = projected
			end
		end
	end

	if item and item:IsA("Model") then
		for _, descendant in ipairs(item:GetDescendants()) do
			if descendant:IsA("BasePart") then
				consider(descendant)
			end
		end
	else
		consider(ref)
	end

	return reach
end

local function collectRefs(selection)
	local refs, fallbacks, sources, seen = {}, {}, {}, {}
	local anyFallback = false
	for _, item in ipairs(selection) do
		local ref, fallback = pickReference(item)
		if ref and not seen[ref] then
			seen[ref] = true
			refs[#refs + 1] = ref
			fallbacks[#fallbacks + 1] = fallback
			sources[#sources + 1] = item
			anyFallback = anyFallback or fallback
			if #refs >= MAX_REFS then
				break
			end
		end
	end
	return refs, fallbacks, sources, anyFallback
end

-- Flip facing without moving the mesh.
-- Model: rotate WorldPivot only, then restore part CFrames.
-- BasePart: rotate PivotOffset only (keeps the part CFrame / mesh put).
local function flipFrontItem(item)
	if typeof(item) ~= "Instance" then
		return false
	end
	if item:IsA("ServiceProvider") or item == workspace then
		return false
	end
	local turn = CFrame.Angles(0, math.pi, 0)
	if item:IsA("Model") then
		-- With PrimaryPart, model pivot is driven by that part's PivotOffset.
		local primary = item.PrimaryPart
		if primary and primary:IsA("BasePart") then
			primary.PivotOffset = primary.PivotOffset * turn
			return true
		end
		-- No PrimaryPart: rotate WorldPivot, then put every part back so the
		-- mesh does not turn with the facing change.
		local pivot = item:GetPivot()
		local parts, cframes = {}, {}
		for _, d in ipairs(item:GetDescendants()) do
			if d:IsA("BasePart") then
				parts[#parts + 1] = d
				cframes[#cframes + 1] = d.CFrame
			end
		end
		if #parts == 0 then
			return false
		end
		item.WorldPivot = pivot * turn
		for index, part in ipairs(parts) do
			part.CFrame = cframes[index]
		end
		return true
	end
	if item:IsA("BasePart") then
		item.PivotOffset = item.PivotOffset * turn
		return true
	end
	return false
end

local function flipFrontSelection(selection)
	local count = 0
	local seen = {}
	for _, item in ipairs(selection) do
		if typeof(item) == "Instance" and not seen[item] then
			seen[item] = true
			if flipFrontItem(item) then
				count += 1
			end
		end
	end
	return count
end

local function collectFlipTargets(selection)
	local targets, seen = {}, {}
	for _, item in ipairs(selection) do
		if typeof(item) == "Instance"
			and not seen[item]
			and not item:IsA("ServiceProvider")
			and item ~= workspace
			and (item:IsA("Model") or item:IsA("BasePart"))
		then
			seen[item] = true
			targets[#targets + 1] = item
		end
	end
	return targets
end

local function flatUnit(v)
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 0.05 then
		return nil
	end
	return f.Unit
end

local function signedYawDegrees(fromLook, toLook)
	local a = flatUnit(fromLook)
	local b = flatUnit(toLook)
	if not a or not b then
		return nil
	end
	local err = math.atan2(a.X * b.Z - a.Z * b.X, a:Dot(b))
	return math.deg(err)
end

-- Shared badge: dark pill + coloured rim + rich text, auto-sized to content.
local function makeBadge(parent, adornee, name, rimColor, richText)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = name
	billboard.Size = UDim2.fromOffset(460, 26)
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.Adornee = adornee
	billboard.Parent = parent

	-- Dark pill so the label stays readable over bright sky and water.
	local pill = Instance.new("Frame")
	pill.Name = "Pill"
	pill.AnchorPoint = Vector2.new(0.5, 0.5)
	pill.Position = UDim2.fromScale(0.5, 0.5)
	pill.Size = UDim2.fromOffset(0, 22)
	pill.AutomaticSize = Enum.AutomaticSize.X
	pill.BackgroundColor3 = BADGE_BG
	pill.BackgroundTransparency = 0.1
	pill.BorderSizePixel = 0
	pill.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 11)
	corner.Parent = pill

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = rimColor
	stroke.Thickness = 1.5
	stroke.Transparency = 0.2
	stroke.Parent = pill

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 10)
	padding.PaddingRight = UDim.new(0, 11)
	padding.Parent = pill

	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromOffset(0, 22)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.RichText = true
	label.TextColor3 = rimColor
	label.TextStrokeTransparency = 1
	label.Text = richText
	label.Parent = pill

	return billboard, label
end

local function computeAxisLayout(refs, fallbacks, sources)
	local layouts = {}
	local first = refs[1]
	for index, part in ipairs(refs) do
		local axisDirs, lengths = {}, {}
		local source = sources and sources[index]
		local pivot = resolvePivot(source, part)
		for axisIndex, axis in ipairs(AXIS) do
			local dir = axis.vector(pivot)
			axisDirs[axisIndex] = dir.Magnitude > 0.05 and dir.Unit or Vector3.new(0, 1, 0)
		end
		local reach = measureReach(source, part, axisDirs)

		local longest = 0
		for axisIndex in ipairs(AXIS) do
			local overhang = math.max(reach[axisIndex] * AXIS_OVERHANG_RATIO, AXIS_OVERHANG_MIN)
			lengths[axisIndex] = math.max(reach[axisIndex] + overhang, AXIS_MIN_LENGTH)
			longest = math.max(longest, lengths[axisIndex])
		end
		local thickness = math.max(longest * AXIS_THICKNESS_RATIO, AXIS_MIN_THICKNESS)

		local partColor = PART_COLORS[((index - 1) % #PART_COLORS) + 1]
		local yawText = ""
		if index > 1 then
			local yaw = signedYawDegrees(resolvePivot(sources and sources[1], first).LookVector, pivot.LookVector)
			if yaw then
				yawText = string.format("vs %s  %.1f\u{00B0}", first.Name, yaw)
			else
				yawText = string.format("vs %s  n/a", first.Name)
			end
		elseif #refs > 1 then
			yawText = "REF"
		end

		layouts[index] = {
			part = part,
			source = source,
			pivot = pivot,
			lengths = lengths,
			thickness = thickness,
			partColor = partColor,
			yawText = yawText,
			fallback = fallbacks[index] == true,
		}
	end
	return layouts
end

local function applyAxisTransform(stick, tip, pivot, axis, length, thickness)
	local look = axis.vector(pivot)
	if look.Magnitude < 0.05 then
		return
	end
	look = look.Unit
	local origin = pivot.Position
	local tipSize = thickness * AXIS_TIP_RATIO
	stick.Size = Vector3.new(thickness, thickness, length)
	stick.CFrame = CFrame.lookAt(origin, origin + look) * CFrame.new(0, 0, -length * 0.5)
	tip.Size = Vector3.new(tipSize, tipSize, tipSize)
	tip.CFrame = CFrame.new(origin + look * (length + tipSize * 0.6))
end

local function makeAxisParts(folder, part, axis, color)
	local stick = Instance.new("Part")
	stick.Name = string.format("%s_%s", part.Name, axis.key)
	stick.Anchored = true
	stick.CanCollide = false
	stick.CanQuery = false
	stick.CanTouch = false
	stick.CastShadow = false
	stick.Locked = true
	stick.Material = Enum.Material.Neon
	stick.Color = color
	stick.Parent = folder

	local tip = Instance.new("Part")
	tip.Name = stick.Name .. "_Tip"
	tip.Anchored = true
	tip.CanCollide = false
	tip.CanQuery = false
	tip.CanTouch = false
	tip.CastShadow = false
	tip.Locked = true
	tip.Material = Enum.Material.Neon
	tip.Color = color
	tip.Shape = Enum.PartType.Ball
	tip.Parent = folder

	return stick, tip
end

-- Full rebuild only when the selection set changes. Heartbeat just moves parts
-- in place so Explorer does not flash from destroy/recreate every frame.
local function rebuildArrows(refs, fallbacks, sources)
	clearArrows()
	if #refs == 0 then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Archivable = false
	folder.Parent = workspace
	arrowFolder = folder

	local layouts = computeAxisLayout(refs, fallbacks, sources)
	for index, layout in ipairs(layouts) do
		for axisIndex, axis in ipairs(AXIS) do
			local color = (axis.key == "FRONT" and #refs > 1) and layout.partColor or axis.color
			local metaText = nil
			if axis.key == "FRONT" then
				metaText = layout.yawText
			end

			local stick, tip = makeAxisParts(folder, layout.part, axis, color)
			applyAxisTransform(stick, tip, layout.pivot, axis, layout.lengths[axisIndex], layout.thickness)

			local text = string.format('<font color="%s">%s  %s</font>', toHex(color), AXIS_GLYPH[axis.key], axis.key)
			if layout.part.Name ~= "" then
				text ..= string.format('   <font color="%s">%s</font>', toHex(BADGE_NAME), escapeRich(layout.part.Name))
			end
			if metaText and metaText ~= "" then
				text ..= string.format('   <font color="%s">%s</font>', toHex(BADGE_META), escapeRich(metaText))
			end
			local _, label = makeBadge(tip, tip, "Label", color, text)

			axisEntries[#axisEntries + 1] = {
				refIndex = index,
				axisIndex = axisIndex,
				stick = stick,
				tip = tip,
				label = label,
				color = color,
			}
		end

		if layout.fallback then
			local warnText = string.format(
				'<font color="%s">\u{26A0}  no PrimaryPart</font>',
				toHex(BADGE_WARN)
			)
			makeBadge(folder, layout.part, "OriginWarning", BADGE_WARN, warnText)
		end
	end
end

local function refreshArrows(refs, fallbacks, sources)
	if #refs == 0 then
		return
	end
	if not arrowFolder or not arrowFolder.Parent or #axisEntries == 0 then
		rebuildArrows(refs, fallbacks, sources)
		return
	end

	local layouts = computeAxisLayout(refs, fallbacks, sources)
	for _, entry in ipairs(axisEntries) do
		local layout = layouts[entry.refIndex]
		local axis = AXIS[entry.axisIndex]
		if not layout or not axis or not entry.stick.Parent or not entry.tip.Parent then
			rebuildArrows(refs, fallbacks, sources)
			return
		end
		applyAxisTransform(
			entry.stick,
			entry.tip,
			layout.pivot,
			axis,
			layout.lengths[entry.axisIndex],
			layout.thickness
		)
		if axis.key == "FRONT" and entry.label then
			local metaText = layout.yawText
			local text = string.format(
				'<font color="%s">%s  %s</font>',
				toHex(entry.color),
				AXIS_GLYPH[axis.key],
				axis.key
			)
			if layout.part.Name ~= "" then
				text ..= string.format(
					'   <font color="%s">%s</font>',
					toHex(BADGE_NAME),
					escapeRich(layout.part.Name)
				)
			end
			if metaText and metaText ~= "" then
				text ..= string.format(
					'   <font color="%s">%s</font>',
					toHex(BADGE_META),
					escapeRich(metaText)
				)
			end
			entry.label.Text = text
		end
	end
end

local function redraw(refs, fallbacks, sources)
	rebuildArrows(refs, fallbacks, sources)
end

local function untrack()
	for _, conn in ipairs(trackedConns) do
		conn:Disconnect()
	end
	trackedConns = {}
	if heartbeatConn then
		heartbeatConn:Disconnect()
		heartbeatConn = nil
	end
end

local function onTrackedChanged()
	if not liveEnabled then
		return
	end
	local now = os.clock()
	if now - lastDrawClock < REDRAW_INTERVAL then
		return
	end
	lastDrawClock = now
	-- Move existing sticks only — do not destroy/recreate (Explorer flicker).
	refreshArrows(currentRefs, currentFallbacks, currentSources)
end

local function track(refs, sources)
	untrack()
	local function watch(inst)
		if not (inst and inst:IsA("BasePart")) then
			return
		end
		trackedConns[#trackedConns + 1] = inst:GetPropertyChangedSignal("CFrame"):Connect(onTrackedChanged)
		trackedConns[#trackedConns + 1] = inst:GetPropertyChangedSignal("Size"):Connect(onTrackedChanged)
		trackedConns[#trackedConns + 1] = inst:GetPropertyChangedSignal("PivotOffset"):Connect(onTrackedChanged)
		trackedConns[#trackedConns + 1] = inst.AncestryChanged:Connect(function()
			if not inst:IsDescendantOf(game) then
				update(false)
			end
		end)
	end
	for index, ref in ipairs(refs) do
		watch(ref)
		local source = sources and sources[index]
		if typeof(source) == "Instance" and source:IsA("Model") then
			trackedConns[#trackedConns + 1] = source:GetPropertyChangedSignal("WorldPivot"):Connect(onTrackedChanged)
			local n = 0
			for _, d in ipairs(source:GetDescendants()) do
				if d:IsA("BasePart") and d ~= ref then
					watch(d)
					n += 1
					if n >= 6 then
						break
					end
				end
			end
		end
	end
	heartbeatConn = RunService.Heartbeat:Connect(onTrackedChanged)
end

update = function(force)
	local refs, fallbacks, sources, anyFallback = collectRefs(Selection:Get())
	local restored = false

	if #refs == 0 and force and #lastRefs > 0 then
		local alive, aliveFallbacks, aliveSources = {}, {}, {}
		for index, ref in ipairs(lastRefs) do
			if ref.Parent and ref:IsDescendantOf(game) then
				alive[#alive + 1] = ref
				aliveFallbacks[#aliveFallbacks + 1] = lastFallbacks[index]
				aliveSources[#aliveSources + 1] = lastSources[index]
				anyFallback = anyFallback or lastFallbacks[index] == true
			end
		end
		if #alive > 0 then
			refs = alive
			fallbacks = aliveFallbacks
			sources = aliveSources
			restored = true
		end
	end

	if #refs == 0 then
		currentRefs = {}
		currentFallbacks = {}
		currentSources = {}
		untrack()
		clearArrows()
		if force then
			toast("Select a part or model first.")
		end
		return
	end

	if not restored then
		lastRefs = refs
		lastFallbacks = fallbacks
		lastSources = sources
	end
	currentRefs = refs
	currentFallbacks = fallbacks
	currentSources = sources
	track(refs, sources)
	redraw(refs, fallbacks, sources)

	if force then
		if restored then
			toast(string.format("Nothing selected - showing last selection (%d part(s)).", #refs))
		elseif anyFallback then
			toast("No PrimaryPart set - using the largest part as reference.")
		else
			print(string.format(
				"[Show Direction] %d part(s). Green = FRONT(-Z), Red = RIGHT(+X), Blue = UP(+Y).",
				#refs
			))
		end
	end
end

local function ensureLive()
	if liveEnabled then
		return
	end
	liveEnabled = true
	selectionConn = Selection.SelectionChanged:Connect(function()
		if liveEnabled then
			update(false)
		end
	end)
end

local function stopLive()
	liveEnabled = false
	if selectionConn then
		selectionConn:Disconnect()
		selectionConn = nil
	end
	untrack()
	currentRefs = {}
	currentFallbacks = {}
	currentSources = {}
end

local function doShow()
	ensureLive()
	update(true)
end

local function doClear()
	stopLive()
	clearArrows()
	clearToast()
	lastRefs = {}
	lastFallbacks = {}
	lastSources = {}
end

local function doFlip()
	local targets = collectFlipTargets(Selection:Get())
	local usingLast = false

	if #targets == 0 then
		local alive = {}
		for _, item in ipairs(lastSources) do
			if typeof(item) == "Instance" and item.Parent and item:IsDescendantOf(game) then
				alive[#alive + 1] = item
			end
		end
		targets = collectFlipTargets(alive)
		usingLast = #targets > 0
	end

	if #targets == 0 then
		toast("Select a part or model first.")
		return
	end

	ChangeHistoryService:SetWaypoint("Before Flip Front")
	local count = flipFrontSelection(targets)
	ChangeHistoryService:SetWaypoint("Flip Front/Back")

	if count == 0 then
		toast("Select a part or model first.")
		return
	end

	if usingLast then
		toast(string.format("Nothing selected - flipped facing on last selection (%d). Appearance unchanged.", count))
	else
		toast(string.format("Flipped front/back facing on %d object(s). Appearance unchanged.", count))
	end
	if liveEnabled then
		update(false)
	end
end

local function doToggleCollision()
	if collisionToggleOn then
		setCollisionViz(false)
	else
		setCollisionViz(true)
	end
	refreshCollisionToggle()
end

local function styleCorner(parent, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or 6)
	corner.Parent = parent
	return corner
end

local function styleStroke(parent, color)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or BTN_BORDER
	stroke.Thickness = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

local function makeActionButton(parent, text, layoutOrder, iconImage)
	local button = Instance.new("TextButton")
	button.Name = text:gsub("%s+", "")
	button.LayoutOrder = layoutOrder
	button.Size = UDim2.new(1, 0, 0, 34)
	button.BackgroundColor3 = BTN_BG
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.Text = ""
	button.Parent = parent
	styleCorner(button, 6)
	styleStroke(button, BTN_BORDER)

	local row = Instance.new("Frame")
	row.Name = "Content"
	row.BackgroundTransparency = 1
	row.Size = UDim2.fromScale(1, 1)
	row.Active = false
	row.Parent = button

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = row

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Left
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = row

	if iconImage then
		local icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.BackgroundTransparency = 1
		icon.LayoutOrder = 1
		icon.Size = UDim2.fromOffset(18, 18)
		icon.Image = iconImage
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Active = false
		icon.Parent = row
	end

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.LayoutOrder = 2
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.new(0, 0, 1, 0)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 13
	label.TextColor3 = PANEL_INK
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Text = text
	label.Active = false
	label.Parent = row

	return button
end

local function destroyPanel()
	if panelGui then
		panelGui:Destroy()
		panelGui = nil
	end
	collisionToggleButton = nil
	openButton:SetActive(false)
end

local function setPanelOpen(open)
	if open then
		if panelGui and panelGui.Parent then
			panelGui.Enabled = true
			openButton:SetActive(true)
			refreshCollisionToggle()
			return
		end
	else
		if panelGui then
			panelGui.Enabled = false
		end
		openButton:SetActive(false)
		return
	end

	local old = CoreGui:FindFirstChild(PANEL_NAME)
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = PANEL_NAME
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 1000
	gui.Parent = CoreGui
	panelGui = gui

	-- RigEdit-style floating panel on the right of the viewport.
	local root = Instance.new("Frame")
	root.Name = "Frame"
	root.AnchorPoint = Vector2.new(1, 0)
	root.Position = UDim2.new(1, -16, 0, 120)
	root.Size = UDim2.fromOffset(230, 0)
	root.AutomaticSize = Enum.AutomaticSize.Y
	root.BackgroundColor3 = PANEL_BG
	root.BorderSizePixel = 0
	root.Parent = gui
	styleCorner(root, 8)
	styleStroke(root, Color3.fromRGB(190, 196, 206))

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = root

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = root

	local titleRow = Instance.new("Frame")
	titleRow.Name = "TitleRow"
	titleRow.BackgroundTransparency = 1
	titleRow.Size = UDim2.new(1, 0, 0, 24)
	titleRow.LayoutOrder = 1
	titleRow.Parent = root

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, -28, 1, 0)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = PANEL_INK
	title.Text = "Show Front Direction"
	title.Parent = titleRow

	local closeButton = Instance.new("TextButton")
	closeButton.Name = "Close"
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.new(1, 0, 0.5, 0)
	closeButton.Size = UDim2.fromOffset(22, 22)
	closeButton.BackgroundColor3 = BTN_BG
	closeButton.BorderSizePixel = 0
	closeButton.Font = Enum.Font.GothamBold
	closeButton.TextSize = 14
	closeButton.TextColor3 = PANEL_MUTED
	closeButton.Text = "×"
	closeButton.Parent = titleRow
	styleCorner(closeButton, 5)
	styleStroke(closeButton, BTN_BORDER)

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.BackgroundTransparency = 1
	hint.Size = UDim2.new(1, 0, 0, 28)
	hint.LayoutOrder = 2
	hint.Font = Enum.Font.Gotham
	hint.TextSize = 11
	hint.TextWrapped = true
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextYAlignment = Enum.TextYAlignment.Top
	hint.TextColor3 = PANEL_MUTED
	hint.Text = "Green FRONT / Red RIGHT / Blue UP. Collision is separate."
	hint.Parent = root

	local tools = Instance.new("Frame")
	tools.Name = "Tools"
	tools.BackgroundTransparency = 1
	tools.Size = UDim2.new(1, 0, 0, 0)
	tools.AutomaticSize = Enum.AutomaticSize.Y
	tools.LayoutOrder = 3
	tools.Parent = root

	local toolsLayout = Instance.new("UIListLayout")
	toolsLayout.FillDirection = Enum.FillDirection.Vertical
	toolsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	toolsLayout.Padding = UDim.new(0, 6)
	toolsLayout.Parent = tools

	local showBtn = makeActionButton(tools, "Show Direction", 1, ICON_SHOW)
	local flipBtn = makeActionButton(tools, "Flip Front", 2, ICON_FLIP)
	local clearBtn = makeActionButton(tools, "Clear Direction", 3, ICON_CLEAR)

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.BackgroundColor3 = BTN_BORDER
	divider.BorderSizePixel = 0
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.LayoutOrder = 4
	divider.Parent = root

	local options = Instance.new("Frame")
	options.Name = "Options"
	options.BackgroundTransparency = 1
	options.Size = UDim2.new(1, 0, 0, 0)
	options.AutomaticSize = Enum.AutomaticSize.Y
	options.LayoutOrder = 5
	options.Parent = root

	local optionsLayout = Instance.new("UIListLayout")
	optionsLayout.FillDirection = Enum.FillDirection.Vertical
	optionsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	optionsLayout.Padding = UDim.new(0, 6)
	optionsLayout.Parent = options

	local optionsTitle = Instance.new("TextLabel")
	optionsTitle.BackgroundTransparency = 1
	optionsTitle.Size = UDim2.new(1, 0, 0, 16)
	optionsTitle.LayoutOrder = 1
	optionsTitle.Font = Enum.Font.GothamMedium
	optionsTitle.TextSize = 11
	optionsTitle.TextXAlignment = Enum.TextXAlignment.Left
	optionsTitle.TextColor3 = PANEL_MUTED
	optionsTitle.Text = "OPTIONS"
	optionsTitle.Parent = options

	collisionToggleButton = makeActionButton(options, "Collision Mesh  OFF", 2, ICON_COLLISION)
	collisionToggleButton.Name = "CollisionToggle"
	refreshCollisionToggle()

	closeButton.MouseButton1Click:Connect(function()
		setPanelOpen(false)
	end)
	showBtn.MouseButton1Click:Connect(doShow)
	flipBtn.MouseButton1Click:Connect(doFlip)
	clearBtn.MouseButton1Click:Connect(doClear)
	collisionToggleButton.MouseButton1Click:Connect(doToggleCollision)

	openButton:SetActive(true)
end

openButton.Click:Connect(function()
	local open = not (panelGui and panelGui.Parent and panelGui.Enabled)
	setPanelOpen(open)
end)

plugin.Unloading:Connect(function()
	stopLive()
	setCollisionViz(false)
	clearArrows()
	clearToast()
	destroyPanel()
end)
