local PLUGIN_NAME = "MiniTeamCreate"
local PLUGIN_VERSION = "v1.0"
local PLUGIN_ICON = ""

local HttpService = game:GetService("HttpService")
local Selection = game:GetService("Selection")
local Players = game:GetService("Players")
local StudioService = game:GetService("StudioService")
local StarterPlayer = game:GetService("StarterPlayer")
local InsertService = game:GetService("InsertService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local CollectionService = game:GetService("CollectionService")
local ChangeHistoryService = game:GetService("ChangeHistoryService")

local ScriptEditorService, TeamsService, MaterialService, TextChatService = nil, nil, nil, nil
pcall(function() ScriptEditorService = game:GetService("ScriptEditorService") end)
pcall(function() TeamsService = game:GetService("Teams") end)
pcall(function() MaterialService = game:GetService("MaterialService") end)
pcall(function() TextChatService = game:GetService("TextChatService") end)

local PEER_PALETTE = {
	{ 0.23, 0.51, 0.96 }, { 0.96, 0.36, 0.42 }, { 0.20, 0.80, 0.50 },
	{ 0.96, 0.68, 0.20 }, { 0.68, 0.44, 0.98 }, { 0.14, 0.78, 0.85 },
}

local function loadSetting(key, fallback)
	local ok, val = pcall(function() return plugin:GetSetting(key) end)
	return (ok and val ~= nil) and val or fallback
end

local function saveSetting(key, val)
	pcall(function() plugin:SetSetting(key, val) end)
end

local function getLocalUserId()
	local ok, uid = pcall(function() return StudioService:GetUserId() end)
	return (ok and type(uid) == "number" and uid > 0) and uid or 0
end

local function getAvatarThumb(userId)
	return (type(userId) == "number" and userId > 0)
		and ("rbxthumb://type=AvatarHeadShot&id=" .. tostring(userId) .. "&w=100&h=100") or ""
end

local function isFinite(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function packCF(cf)
	local c = { cf:GetComponents() }
	for i = 1, 12 do if not isFinite(c[i]) then return nil end end
	return c
end

-- =========================================================================
-- РЕЖИМ 1: MINI TEAM TEST (PLAY MODE / SERVER)
-- =========================================================================
if RunService:IsRunning() then
	if not RunService:IsServer() then return end
	if not loadSetting("MiniTC_Connected", false) or loadSetting("MiniTC_TeamTest", true) == false then return end

	local testUrl = loadSetting("MiniTC_Url", "http://127.0.0.1:34872")
	if testUrl == "" then return end

	local testClientId = "test_" .. HttpService:GenerateGUID(false)
	local myUserId = getLocalUserId()
	local myNick = loadSetting("MiniTC_Nick", "Player")
	local cIdx = ((tonumber(loadSetting("MiniTC_ColorIdx", 1)) or 1) - 1) % #PEER_PALETTE + 1
	local myColor = PEER_PALETTE[cIdx]

	local function testReq(method, path, bodyTable)
		local req = { Url = testUrl .. path, Method = method, Headers = { ["Content-Type"] = "application/json" } }
		if bodyTable then req.Body = HttpService:JSONEncode(bodyTable) end
		local ok, res = pcall(function() return HttpService:RequestAsync(req) end)
		if not ok or not res.Success then return nil end
		local dOk, dec = pcall(function() return HttpService:JSONDecode(res.Body) end)
		return dOk and dec or nil
	end

	if not testReq("GET", "/ping") then return end

	local running = true
	local ghostsFolder = Instance.new("Folder")
	ghostsFolder.Name = "_MiniTC_TeamTest"; ghostsFolder.Archivable = false; ghostsFolder.Parent = workspace
	local ghosts, latestPeerData = {}, {}

	local function attachTag(head, name, userId, col)
		if not head then return end
		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.new(0, 152, 0, 30); bb.StudsOffset = Vector3.new(0, 2.3, 0)
		bb.AlwaysOnTop = true; bb.MaxDistance = 120; bb.Adornee = head; bb.Parent = head
		local pill = Instance.new("Frame"); pill.Size = UDim2.fromScale(1, 1)
		pill.BackgroundColor3 = Color3.fromRGB(18, 19, 24); pill.BackgroundTransparency = 0.15; pill.Parent = bb
		local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 15); c.Parent = pill
		local st = Instance.new("UIStroke"); st.Color = col; st.Thickness = 1.5; st.Parent = pill
		local thumb, off = getAvatarThumb(userId), 10
		if thumb ~= "" then
			local ava = Instance.new("ImageLabel"); ava.Size = UDim2.new(0, 22, 0, 22); ava.Position = UDim2.new(0, 4, 0.5, -11)
			ava.BackgroundColor3 = col; ava.Image = thumb; ava.Parent = pill
			local ac = Instance.new("UICorner"); ac.CornerRadius = UDim.new(1, 0); ac.Parent = ava; off = 30
		end
		local lbl = Instance.new("TextLabel"); lbl.Size = UDim2.new(1, -off - 8, 1, 0); lbl.Position = UDim2.new(0, off, 0, 0)
		lbl.BackgroundTransparency = 1; lbl.Font = Enum.Font.GothamBold; lbl.TextSize = 12; lbl.TextColor3 = Color3.fromRGB(241, 245, 249)
		lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.TextTruncate = Enum.TextTruncate.AtEnd; lbl.Text = name; lbl.Parent = pill
	end

	local function spawnGhost(peer)
		local pid = peer.clientId
		ghosts[pid] = { spawning = true }; latestPeerData[pid] = peer
		task.spawn(function()
			local col = Color3.new((peer.color and peer.color[1]) or 0.23, (peer.color and peer.color[2]) or 0.51, (peer.color and peer.color[3]) or 0.96)
			local uid = peer.userId or 0
			if uid == 0 and peer.name and peer.name ~= "" then pcall(function() uid = Players:GetUserIdFromNameAsync(peer.name) end) end
			local model = nil
			if uid > 0 then local ok, res = pcall(function() return Players:CreateHumanoidModelFromUserId(uid) end); if ok and res then model = res end end
			if not model then
				model = Instance.new("Model")
				local hrp = Instance.new("Part"); hrp.Name = "HumanoidRootPart"; hrp.Size = Vector3.new(2, 2, 1); hrp.Color = col; hrp.Anchored = true; hrp.CanCollide = false; hrp.Parent = model
				local hum = Instance.new("Humanoid"); hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None; hum.Parent = model
				model.PrimaryPart = hrp
			end
			if not running or not ghosts[pid] then model:Destroy(); return end
			model.Name = "TeamTest_" .. peer.name; model.Archivable = false
			for _, d in ipairs(model:GetDescendants()) do
				if d:IsA("BaseScript") then d:Destroy()
				elseif d:IsA("BasePart") then d.CanCollide = false; d.CanTouch = false; d.CanQuery = false; d.Massless = true end
			end
			local hrp = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
			local head = model:FindFirstChild("Head") or hrp
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None end
			local fresh = latestPeerData[pid] or peer
			if hrp then hrp.Anchored = true; if fresh.cframe then hrp.CFrame = CFrame.new(table.unpack(fresh.cframe)) end end
			attachTag(head, peer.name, uid, col); model.Parent = ghostsFolder

			local tracks = {}
			if hum then
				pcall(function()
					local anim = hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)
					local ids = (hum.RigType == Enum.HumanoidRigType.R15)
						and { idle = "rbxassetid://507766666", walk = "rbxassetid://507777826", jump = "rbxassetid://507765000" }
						or { idle = "rbxassetid://180435571", walk = "rbxassetid://180426354", jump = "rbxassetid://125750702" }
					for k, aid in pairs(ids) do
						local a = Instance.new("Animation"); a.AnimationId = aid
						local tr = anim:LoadAnimation(a); tr.Looped = (k ~= "jump"); tracks[k] = tr
					end
					if tracks.idle then tracks.idle:Play() end
				end)
			end
			ghosts[pid] = { spawning = false, model = model, hrp = hrp, targetCFrame = hrp and hrp.CFrame or nil, tracks = tracks, currentAnim = "idle" }
		end)
	end

	local hbConn = RunService.Heartbeat:Connect(function(dt)
		local alpha = 1 - math.exp(-15 * math.min(dt, 0.1))
		for _, g in pairs(ghosts) do
			if not g.spawning and g.hrp and g.hrp.Parent and g.targetCFrame then
				g.hrp.CFrame = ((g.hrp.Position - g.targetCFrame.Position).Magnitude > 40) and g.targetCFrame or g.hrp.CFrame:Lerp(g.targetCFrame, alpha)
			end
		end
	end)

	plugin.Unloading:Connect(function()
		if not running then return end
		running = false
		if hbConn then hbConn:Disconnect() end
		pcall(function() testReq("POST", "/test/leave", { clientId = testClientId }) end)
		if ghostsFolder then pcall(function() ghostsFolder:Destroy() end) end
	end)

	task.spawn(function()
		while running do
			local lp = Players:GetPlayers()[1]
			local char = lp and lp.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			local res = testReq("POST", "/test/sync", {
				clientId = testClientId, userId = myUserId, name = myNick, color = myColor,
				cframe = hrp and packCF(hrp.CFrame) or nil,
				moveMag = hum and hum.MoveDirection.Magnitude or 0,
				state = hum and hum:GetState().Name or "Running",
			})
			if res and res.players then
				local seen = {}
				for _, peer in ipairs(res.players) do
					seen[peer.clientId] = true; latestPeerData[peer.clientId] = peer
					local g = ghosts[peer.clientId]
					if not g then spawnGhost(peer)
					elseif not g.spawning then
						if peer.cframe then g.targetCFrame = CFrame.new(table.unpack(peer.cframe)) end
						local desired = (peer.state == "Jumping" or peer.state == "Freefall") and "jump"
							or ((peer.moveMag or 0) > 0.1 and "walk" or "idle")
						if desired ~= g.currentAnim and g.tracks then
							if g.tracks[g.currentAnim] then pcall(function() g.tracks[g.currentAnim]:Stop(0.15) end) end
							if g.tracks[desired] then pcall(function() g.tracks[desired]:Play(0.15) end) end
							g.currentAnim = desired
						end
					end
				end
				for pid, g in pairs(ghosts) do
					if not seen[pid] then if g.model then pcall(function() g.model:Destroy() end) end; ghosts[pid] = nil; latestPeerData[pid] = nil end
				end
			end
			task.wait(0.1)
		end
	end)
	return
end

-- =========================================================================
-- РЕЖИМ 2: РЕДАКТОР (EDIT MODE v1.0)
-- =========================================================================
if not RunService:IsEdit() then return end
local leftoverTest = workspace:FindFirstChild("_MiniTC_TeamTest")
if leftoverTest then leftoverTest:Destroy() end

local Terrain = workspace.Terrain
local TERRAIN_CHUNK = 32
local TERRAIN_MAX_CHUNKS = 2400
local RENDER_BIND_NAME = "MiniTC_RenderV10"

local MAT_BY_VAL = {}
for _, m in ipairs(Enum.Material:GetEnumItems()) do MAT_BY_VAL[m.Value] = m end

local LIGHTING_ID = "SERVICE:Lighting"
local STARTER_PLAYER_ID = "SERVICE:StarterPlayer"
local TERRAIN_SVC_ID = "SERVICE:Terrain"
local WORKSPACE_SVC_ID = "SERVICE:Workspace"
local HEAD_ATTACHMENTS = { HatAttachment = true, HairAttachment = true, FaceFrontAttachment = true, FaceCenterAttachment = true }

local TERRAIN_KEYWORDS = {
	"terrain", "sculpt", "paint", "smooth", "flatten", "erode", "grow",
	"fill", "clear", "generate", "sea", "subtract", "replace", "voxel", "region", "convert",
}

local ROOTS = {
	Workspace = workspace,
	Terrain = Terrain,
	ReplicatedFirst = game:GetService("ReplicatedFirst"),
	ReplicatedStorage = game:GetService("ReplicatedStorage"),
	ServerScriptService = game:GetService("ServerScriptService"),
	ServerStorage = game:GetService("ServerStorage"),
	StarterGui = game:GetService("StarterGui"),
	StarterPack = game:GetService("StarterPack"),
	Lighting = Lighting,
	SoundService = SoundService,
	Teams = TeamsService,
	MaterialService = MaterialService,
	TextChatService = TextChatService,
	TextChannels = TextChatService and TextChatService:FindFirstChild("TextChannels"),
	TextChatCommands = TextChatService and TextChatService:FindFirstChild("TextChatCommands"),
	StarterPlayer = StarterPlayer,
	StarterPlayerScripts = StarterPlayer:FindFirstChild("StarterPlayerScripts"),
	StarterCharacterScripts = StarterPlayer:FindFirstChild("StarterCharacterScripts"),
}

-- ROOT_LIST содержит только независимые корневые деревья (Terrain обходится через Workspace без дубля)
local ROOT_LIST, ROOT_KEY_MAP = {}, {}
for name, inst in pairs(ROOTS) do
	if inst then ROOT_KEY_MAP[inst] = "ROOT:" .. name end
end
for _, name in ipairs({
	"Workspace", "ReplicatedStorage", "ServerScriptService", "ServerStorage",
	"StarterGui", "StarterPack", "Lighting", "SoundService", "Teams",
	"MaterialService", "TextChatService", "ReplicatedFirst", "StarterPlayer",
}) do
	local inst = ROOTS[name]
	if inst then table.insert(ROOT_LIST, inst) end
end

local TEXTCHAT_BUILTINS = {
	TextChannels = true, TextChatCommands = true,
	ChatWindowConfiguration = true, ChatInputBarConfiguration = true, BubbleChatConfiguration = true,
}

-- Формат свойства: { name, type, enumOrRefClass, readOnly }
local CLASS_SPECS = {
	{ class = "Model", props = { { "PrimaryPart", "ref", "BasePart" }, { "WorldPivot", "cf" } } },
	{ class = "BasePart", props = {
		{ "Size", "v3" }, { "CFrame", "cf" }, { "PivotOffset", "cf" }, { "Color", "c3" },
		{ "Anchored", "p" }, { "CanCollide", "p" }, { "CanTouch", "p" }, { "CanQuery", "p" }, { "Massless", "p" },
		{ "Locked", "p" }, { "Transparency", "p" }, { "Reflectance", "p" }, { "CastShadow", "p" },
		{ "Material", "en", "Material" }, { "MaterialVariant", "p" }, { "CollisionGroup", "p" },
	}},
	{ class = "Part", props = { { "Shape", "en", "PartType" } } },
	{ class = "MeshPart", props = {
		{ "MeshId", "p", nil, true }, { "TextureID", "p" },
		{ "CollisionFidelity", "en", "CollisionFidelity", true }, { "RenderFidelity", "en", "RenderFidelity", true },
	}},
	{ class = "SpawnLocation", props = {
		{ "TeamColor", "bc" }, { "Neutral", "p" }, { "Duration", "p" }, { "AllowTeamChangeOnTouch", "p" }, { "Enabled", "p" },
	}},
	{ class = "VehicleSeat", props = {
		{ "MaxSpeed", "p" }, { "Torque", "p" }, { "TurnSpeed", "p" }, { "HeadsUpDisplay", "p" }, { "Disabled", "p" },
	}},
	{ class = "Tool", props = {
		{ "Grip", "cf" }, { "RequiresHandle", "p" }, { "CanBeDropped", "p" }, { "TextureId", "p" },
		{ "ToolTip", "p" }, { "Enabled", "p" }, { "ManualActivationOnly", "p" },
	}},
	{ class = "SurfaceAppearance", props = {
		{ "ColorMap", "p" }, { "MetalnessMap", "p" }, { "NormalMap", "p" }, { "RoughnessMap", "p" },
		{ "Color", "c3" }, { "AlphaMode", "en", "AlphaMode" },
	}},
	{ class = "MaterialVariant", props = {
		{ "BaseMaterial", "en", "Material" }, { "ColorMap", "p" }, { "MetalnessMap", "p" }, { "NormalMap", "p" },
		{ "RoughnessMap", "p" }, { "StudsPerTile", "p" }, { "MaterialPattern", "en", "MaterialPattern" },
	}},
	{ class = "Clouds", props = { { "Cover", "p" }, { "Density", "p" }, { "Color", "c3" }, { "Enabled", "p" } } },
	{ class = "Team", props = { { "TeamColor", "bc" }, { "AutoAssignable", "p" } } },
	{ class = "TextChatCommand", props = { { "PrimaryAlias", "p" }, { "SecondaryAlias", "p" }, { "Enabled", "p" }, { "AutocompleteVisible", "p" } } },
	{ class = "Attachment", props = { { "CFrame", "cf" }, { "Visible", "p" } } },
	{ class = "Decal", props = { { "Texture", "p" }, { "Color3", "c3" }, { "Transparency", "p" }, { "Face", "en", "NormalId" } } },
	{ class = "Texture", props = { { "StudsPerTileU", "p" }, { "StudsPerTileV", "p" }, { "OffsetStudsU", "p" }, { "OffsetStudsV", "p" } } },
	{ class = "SpecialMesh", props = { { "MeshId", "p" }, { "TextureId", "p" }, { "MeshType", "en", "MeshType" }, { "Scale", "v3" } } },
	{ class = "Highlight", props = { { "Enabled", "p" }, { "FillColor", "c3" }, { "OutlineColor", "c3" }, { "FillTransparency", "p" }, { "OutlineTransparency", "p" } } },
	{ class = "ClickDetector", props = { { "MaxActivationDistance", "p" }, { "CursorIcon", "p" } } },
	{ class = "ProximityPrompt", props = { { "ActionText", "p" }, { "ObjectText", "p" }, { "HoldDuration", "p" }, { "MaxActivationDistance", "p" }, { "Enabled", "p" } } },
	{ class = "PathfindingModifier", props = { { "Label", "p" }, { "PassThrough", "p" } } },
	-- Физика и соединения
	{ class = "WeldConstraint", disableWhileLinking = true, props = { { "Part0", "ref", "BasePart" }, { "Part1", "ref", "BasePart" }, { "Enabled", "p" } } },
	{ class = "Weld", disableWhileLinking = true, props = { { "Part0", "ref", "BasePart" }, { "Part1", "ref", "BasePart" }, { "C0", "cf" }, { "C1", "cf" }, { "Enabled", "p" } } },
	{ class = "Motor6D", disableWhileLinking = true, props = {
		{ "Part0", "ref", "BasePart" }, { "Part1", "ref", "BasePart" }, { "C0", "cf" }, { "C1", "cf" },
		{ "MaxVelocity", "p" }, { "DesiredAngle", "p" }, { "Enabled", "p" },
	}},
	{ class = "NoCollisionConstraint", props = { { "Part0", "ref", "BasePart" }, { "Part1", "ref", "BasePart" }, { "Enabled", "p" } } },
	{ class = "HingeConstraint", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "ActuatorType", "en", "ActuatorType" },
		{ "AngularVelocity", "p" }, { "MotorMaxTorque", "p" }, { "TargetAngle", "p" }, { "LimitsEnabled", "p" },
		{ "LowerAngle", "p" }, { "UpperAngle", "p" }, { "Enabled", "p" }, { "Visible", "p" },
	}},
	{ class = "PrismaticConstraint", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "ActuatorType", "en", "ActuatorType" },
		{ "LimitsEnabled", "p" }, { "LowerLimit", "p" }, { "UpperLimit", "p" }, { "Velocity", "p" },
		{ "MotorMaxForce", "p" }, { "TargetPosition", "p" }, { "ServoMaxForce", "p" }, { "Speed", "p" }, { "Enabled", "p" }, { "Visible", "p" },
	}},
	{ class = "BallSocketConstraint", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "LimitsEnabled", "p" }, { "UpperAngle", "p" },
		{ "TwistLimitsEnabled", "p" }, { "TwistLowerAngle", "p" }, { "TwistUpperAngle", "p" }, { "MaxFrictionTorque", "p" }, { "Enabled", "p" }, { "Visible", "p" },
	}},
	{ class = "RopeConstraint", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Length", "p" }, { "Restitution", "p" },
		{ "Thickness", "p" }, { "Color", "bc" }, { "WinchEnabled", "p" }, { "WinchTarget", "p" }, { "Enabled", "p" }, { "Visible", "p" },
	}},
	{ class = "SpringConstraint", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Damping", "p" }, { "FreeLength", "p" },
		{ "MaxForce", "p" }, { "Stiffness", "p" }, { "LimitsEnabled", "p" }, { "MinLength", "p" }, { "MaxLength", "p" },
		{ "Coils", "p" }, { "Radius", "p" }, { "Thickness", "p" }, { "Enabled", "p" }, { "Visible", "p" },
	}},
	{ class = "AlignPosition", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Mode", "en", "PositionAlignmentMode" },
		{ "Position", "v3" }, { "MaxForce", "p" }, { "MaxVelocity", "p" }, { "Responsiveness", "p" },
		{ "RigidityEnabled", "p" }, { "ApplyAtCenterOfMass", "p" }, { "Enabled", "p" },
	}},
	{ class = "AlignOrientation", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Mode", "en", "OrientationAlignmentMode" },
		{ "CFrame", "cf" }, { "MaxTorque", "p" }, { "MaxAngularVelocity", "p" }, { "Responsiveness", "p" },
		{ "RigidityEnabled", "p" }, { "Enabled", "p" },
	}},
	{ class = "LinearVelocity", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "VelocityConstraintMode", "en", "VelocityConstraintMode" },
		{ "VectorVelocity", "v3" }, { "LineVelocity", "p" }, { "LineDirection", "v3" }, { "PlaneVelocity", "v2" },
		{ "MaxForce", "p" }, { "RelativeTo", "en", "ActuatorRelativeTo" }, { "Enabled", "p" },
	}},
	{ class = "VectorForce", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Force", "v3" }, { "ApplyAtCenterOfMass", "p" },
		{ "RelativeTo", "en", "ActuatorRelativeTo" }, { "Enabled", "p" },
	}},
	-- NPC и персонажи
	{ class = "Humanoid", props = {
		{ "UseJumpPower", "p" }, { "MaxHealth", "p" }, { "Health", "p" }, { "WalkSpeed", "p" }, { "JumpPower", "p" },
		{ "JumpHeight", "p" }, { "HipHeight", "p" }, { "DisplayName", "p" },
		{ "DisplayDistanceType", "en", "HumanoidDisplayDistanceType" }, { "HealthDisplayType", "en", "HumanoidHealthDisplayType" },
		{ "AutoRotate", "p" }, { "PlatformStand", "p" },
	}},
	{ class = "HumanoidDescription", props = {
		{ "HeadColor", "c3" }, { "TorsoColor", "c3" }, { "LeftArmColor", "c3" }, { "RightArmColor", "c3" },
		{ "LeftLegColor", "c3" }, { "RightLegColor", "c3" }, { "Shirt", "p" }, { "Pants", "p" }, { "GraphicTShirt", "p" },
		{ "Face", "p" }, { "Head", "p" }, { "Torso", "p" }, { "LeftArm", "p" }, { "RightArm", "p" }, { "LeftLeg", "p" }, { "RightLeg", "p" },
		{ "HatAccessory", "p" }, { "HairAccessory", "p" }, { "FaceAccessory", "p" }, { "NeckAccessory", "p" },
		{ "ShouldersAccessory", "p" }, { "FrontAccessory", "p" }, { "BackAccessory", "p" }, { "WaistAccessory", "p" },
		{ "HeightScale", "p" }, { "WidthScale", "p" }, { "DepthScale", "p" }, { "HeadScale", "p" }, { "BodyTypeScale", "p" }, { "ProportionScale", "p" },
	}},
	{ class = "Shirt", props = { { "ShirtTemplate", "p" }, { "Color3", "c3" } } },
	{ class = "Pants", props = { { "PantsTemplate", "p" }, { "Color3", "c3" } } },
	{ class = "ShirtGraphic", props = { { "Graphic", "p" }, { "Color3", "c3" } } },
	{ class = "BodyColors", props = {
		{ "HeadColor3", "c3" }, { "TorsoColor3", "c3" }, { "LeftArmColor3", "c3" },
		{ "RightArmColor3", "c3" }, { "LeftLegColor3", "c3" }, { "RightLegColor3", "c3" },
	}},
	{ class = "Animation", props = { { "AnimationId", "p" } } },
	{ class = "Accessory", props = { { "AttachmentPoint", "cf" }, { "AccessoryType", "en", "AccessoryType" } } },
	-- Свет, огонь, дым, эффекты, постобработка
	{ class = "Light", props = { { "Color", "c3" }, { "Brightness", "p" }, { "Range", "p" }, { "Enabled", "p" }, { "Shadows", "p" } } },
	{ class = "SpotLight", props = { { "Angle", "p" }, { "Face", "en", "NormalId" } } },
	{ class = "SurfaceLight", props = { { "Angle", "p" }, { "Face", "en", "NormalId" } } },
	{ class = "Fire", props = { { "Color", "c3" }, { "SecondaryColor", "c3" }, { "Heat", "p" }, { "Size", "p" }, { "TimeScale", "p" }, { "Enabled", "p" } } },
	{ class = "Smoke", props = { { "Color", "c3" }, { "Opacity", "p" }, { "RiseVelocity", "p" }, { "Size", "p" }, { "TimeScale", "p" }, { "Enabled", "p" } } },
	{ class = "Sparkles", props = { { "SparkleColor", "c3" }, { "TimeScale", "p" }, { "Enabled", "p" } } },
	{ class = "ForceField", props = { { "Visible", "p" } } },
	{ class = "ParticleEmitter", props = {
		{ "Enabled", "p" }, { "Texture", "p" }, { "Color", "cs" }, { "Size", "ns" }, { "Transparency", "ns" },
		{ "Lifetime", "nr" }, { "Rate", "p" }, { "Speed", "nr" }, { "Rotation", "nr" }, { "RotSpeed", "nr" },
		{ "SpreadAngle", "v2" }, { "Acceleration", "v3" }, { "Drag", "p" }, { "LightEmission", "p" },
		{ "LightInfluence", "p" }, { "ZOffset", "p" }, { "LockedToPart", "p" }, { "TimeScale", "p" },
		{ "EmissionDirection", "en", "NormalId" }, { "Orientation", "en", "ParticleOrientation" },
		{ "VelocityInheritance", "p" }, { "Squash", "ns" }, { "Brightness", "p" },
		{ "Shape", "en", "ParticleEmitterShape" }, { "ShapeInOut", "en", "ParticleEmitterShapeInOut" },
		{ "ShapeStyle", "en", "ParticleEmitterShapeStyle" }, { "ShapePartial", "p" },
		{ "FlipbookLayout", "en", "ParticleFlipbookLayout" }, { "FlipbookMode", "en", "ParticleFlipbookMode" },
		{ "FlipbookFramerate", "nr" }, { "WindAffectsDrag", "p" },
	}},
	{ class = "Beam", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Enabled", "p" },
		{ "Color", "cs" }, { "Transparency", "ns" }, { "Texture", "p" }, { "TextureLength", "p" }, { "TextureSpeed", "p" },
		{ "TextureMode", "en", "TextureMode" }, { "Width0", "p" }, { "Width1", "p" }, { "CurveSize0", "p" },
		{ "CurveSize1", "p" }, { "Segments", "p" }, { "FaceCamera", "p" }, { "LightEmission", "p" }, { "LightInfluence", "p" }, { "ZOffset", "p" },
	}},
	{ class = "Trail", props = {
		{ "Attachment0", "ref", "Attachment" }, { "Attachment1", "ref", "Attachment" }, { "Enabled", "p" },
		{ "Color", "cs" }, { "Transparency", "ns" }, { "WidthScale", "ns" }, { "Texture", "p" }, { "TextureLength", "p" },
		{ "TextureMode", "en", "TextureMode" }, { "Lifetime", "p" }, { "MaxLength", "p" }, { "MinLength", "p" },
		{ "FaceCamera", "p" }, { "LightEmission", "p" }, { "LightInfluence", "p" },
	}},
	{ class = "BloomEffect", props = { { "Enabled", "p" }, { "Intensity", "p" }, { "Size", "p" }, { "Threshold", "p" } } },
	{ class = "BlurEffect", props = { { "Enabled", "p" }, { "Size", "p" } } },
	{ class = "SunRaysEffect", props = { { "Enabled", "p" }, { "Intensity", "p" }, { "Spread", "p" } } },
	{ class = "DepthOfFieldEffect", props = { { "Enabled", "p" }, { "FarIntensity", "p" }, { "FocusDistance", "p" }, { "InFocusRadius", "p" }, { "NearIntensity", "p" } } },
	{ class = "ColorCorrectionEffect", props = { { "Enabled", "p" }, { "Brightness", "p" }, { "Contrast", "p" }, { "Saturation", "p" }, { "TintColor", "c3" } } },
	{ class = "Atmosphere", props = { { "Density", "p" }, { "Offset", "p" }, { "Color", "c3" }, { "Decay", "c3" }, { "Glare", "p" }, { "Haze", "p" } } },
	{ class = "Sky", props = {
		{ "SkyboxBk", "p" }, { "SkyboxDn", "p" }, { "SkyboxFt", "p" }, { "SkyboxLf", "p" }, { "SkyboxRt", "p" }, { "SkyboxUp", "p" },
		{ "CelestialBodiesShown", "p" }, { "MoonAngularSize", "p" }, { "SunAngularSize", "p" }, { "StarCount", "p" },
	}},
	-- Звук
	{ class = "Sound", props = {
		{ "SoundId", "p" }, { "Volume", "p" }, { "Looped", "p" }, { "PlaybackSpeed", "p" }, { "RollOffMinDistance", "p" },
		{ "RollOffMaxDistance", "p" }, { "RollOffMode", "en", "RollOffMode" }, { "PlayOnRemove", "p" }, { "SoundGroup", "ref", "SoundGroup" },
	}},
	{ class = "SoundGroup", props = { { "Volume", "p" } } },
	{ class = "SoundEffect", props = { { "Enabled", "p" }, { "Priority", "p" } } },
	{ class = "ReverbSoundEffect", props = { { "DecayTime", "p" }, { "Density", "p" }, { "Diffusion", "p" }, { "DryLevel", "p" }, { "WetLevel", "p" } } },
	{ class = "EqualizerSoundEffect", props = { { "HighGain", "p" }, { "LowGain", "p" }, { "MidGain", "p" } } },
	{ class = "EchoSoundEffect", props = { { "Delay", "p" }, { "DryLevel", "p" }, { "Feedback", "p" }, { "WetLevel", "p" } } },
	{ class = "PitchShiftSoundEffect", props = { { "Octave", "p" } } },
	{ class = "DistortionSoundEffect", props = { { "Level", "p" } } },
	{ class = "CompressorSoundEffect", props = { { "Attack", "p" }, { "GainMakeup", "p" }, { "Release", "p" }, { "Threshold", "p" }, { "Ratio", "p" } } },
	{ class = "ChorusSoundEffect", props = { { "Depth", "p" }, { "Mix", "p" }, { "Rate", "p" } } },
	{ class = "FlangeSoundEffect", props = { { "Depth", "p" }, { "Mix", "p" }, { "Rate", "p" } } },
	{ class = "TremoloSoundEffect", props = { { "Depth", "p" }, { "Duty", "p" }, { "Frequency", "p" } } },
	-- Скрипты и все *Value
	{ class = "BaseScript", props = { { "Enabled", "p" } } },
	{ class = "Script", props = { { "RunContext", "en", "RunContext" } } },
	{ class = "StringValue", props = { { "Value", "p" } } },
	{ class = "IntValue", props = { { "Value", "p" } } },
	{ class = "NumberValue", props = { { "Value", "p" } } },
	{ class = "BoolValue", props = { { "Value", "p" } } },
	{ class = "ObjectValue", props = { { "Value", "ref", "Instance" } } },
	{ class = "Color3Value", props = { { "Value", "c3" } } },
	{ class = "Vector3Value", props = { { "Value", "v3" } } },
	{ class = "CFrameValue", props = { { "Value", "cf" } } },
	{ class = "BrickColorValue", props = { { "Value", "bc" } } },
	-- Полный UI (включая современные шрифты FontFace)
	{ class = "GuiObject", props = {
		{ "Position", "u2" }, { "Size", "u2" }, { "AnchorPoint", "v2" }, { "Rotation", "p" }, { "Visible", "p" },
		{ "ZIndex", "p" }, { "LayoutOrder", "p" }, { "BackgroundColor3", "c3" }, { "BackgroundTransparency", "p" },
		{ "BorderSizePixel", "p" }, { "BorderColor3", "c3" }, { "ClipsDescendants", "p" },
		{ "AutomaticSize", "en", "AutomaticSize" }, { "SizeConstraint", "en", "SizeConstraint" }, { "Active", "p" },
	}},
	{ class = "ScrollingFrame", props = {
		{ "CanvasSize", "u2" }, { "AutomaticCanvasSize", "en", "AutomaticSize" }, { "ScrollBarThickness", "p" },
		{ "ScrollingDirection", "en", "ScrollingDirection" }, { "ScrollBarImageColor3", "c3" },
		{ "ScrollBarImageTransparency", "p" }, { "CanvasPosition", "v2" },
	}},
	{ class = "CanvasGroup", props = { { "GroupColor3", "c3" }, { "GroupTransparency", "p" } } },
	{ class = "ViewportFrame", props = {
		{ "Ambient", "c3" }, { "LightColor", "c3" }, { "LightDirection", "v3" },
		{ "ImageColor3", "c3" }, { "ImageTransparency", "p" },
	}},
	{ class = "TextLabel", props = {
		{ "Text", "p" }, { "TextColor3", "c3" }, { "TextSize", "p" }, { "TextScaled", "p" }, { "TextWrapped", "p" },
		{ "Font", "en", "Font" }, { "FontFace", "ff" },
		{ "TextXAlignment", "en", "TextXAlignment" }, { "TextYAlignment", "en", "TextYAlignment" },
		{ "RichText", "p" }, { "TextTransparency", "p" }, { "TextStrokeColor3", "c3" }, { "TextStrokeTransparency", "p" },
		{ "TextTruncate", "en", "TextTruncate" }, { "LineHeight", "p" },
	}},
	{ class = "TextButton", props = {
		{ "Text", "p" }, { "TextColor3", "c3" }, { "TextSize", "p" }, { "TextScaled", "p" }, { "TextWrapped", "p" },
		{ "Font", "en", "Font" }, { "FontFace", "ff" },
		{ "TextXAlignment", "en", "TextXAlignment" }, { "TextYAlignment", "en", "TextYAlignment" },
		{ "RichText", "p" }, { "TextTransparency", "p" }, { "TextStrokeColor3", "c3" }, { "TextStrokeTransparency", "p" },
		{ "TextTruncate", "en", "TextTruncate" }, { "LineHeight", "p" },
	}},
	{ class = "TextBox", props = {
		{ "Text", "p" }, { "TextColor3", "c3" }, { "TextSize", "p" }, { "TextScaled", "p" }, { "TextWrapped", "p" },
		{ "Font", "en", "Font" }, { "FontFace", "ff" },
		{ "TextXAlignment", "en", "TextXAlignment" }, { "TextYAlignment", "en", "TextYAlignment" },
		{ "RichText", "p" }, { "TextTransparency", "p" }, { "TextStrokeColor3", "c3" }, { "TextStrokeTransparency", "p" },
		{ "PlaceholderText", "p" }, { "PlaceholderColor3", "c3" }, { "ClearTextOnFocus", "p" }, { "MultiLine", "p" },
	}},
	{ class = "ImageLabel", props = {
		{ "Image", "p" }, { "ImageColor3", "c3" }, { "ImageTransparency", "p" },
		{ "ScaleType", "en", "ScaleType" }, { "SliceCenter", "rect" }, { "SliceScale", "p" }, { "TileSize", "u2" },
	}},
	{ class = "ImageButton", props = {
		{ "Image", "p" }, { "ImageColor3", "c3" }, { "ImageTransparency", "p" },
		{ "ScaleType", "en", "ScaleType" }, { "SliceCenter", "rect" }, { "SliceScale", "p" }, { "TileSize", "u2" },
	}},
	{ class = "ScreenGui", props = {
		{ "Enabled", "p" }, { "ResetOnSpawn", "p" }, { "DisplayOrder", "p" },
		{ "IgnoreGuiInset", "p" }, { "ZIndexBehavior", "en", "ZIndexBehavior" },
	}},
	{ class = "BillboardGui", props = {
		{ "Enabled", "p" }, { "Size", "u2" }, { "StudsOffset", "v3" }, { "ExtentsOffset", "v3" },
		{ "AlwaysOnTop", "p" }, { "MaxDistance", "p" }, { "ClipsDescendants", "p" },
	}},
	{ class = "SurfaceGui", props = {
		{ "Enabled", "p" }, { "Face", "en", "NormalId" }, { "CanvasSize", "v2" },
		{ "SizingMode", "en", "SurfaceGuiSizingMode" }, { "PixelsPerStud", "p" }, { "AlwaysOnTop", "p" }, { "LightInfluence", "p" },
	}},
	{ class = "UICorner", props = { { "CornerRadius", "u1" } } },
	{ class = "UIStroke", props = {
		{ "Color", "c3" }, { "Thickness", "p" }, { "Transparency", "p" },
		{ "ApplyStrokeMode", "en", "ApplyStrokeMode" }, { "LineJoinMode", "en", "LineJoinMode" }, { "Enabled", "p" },
	}},
	{ class = "UIGradient", props = { { "Color", "cs" }, { "Transparency", "ns" }, { "Offset", "v2" }, { "Rotation", "p" }, { "Enabled", "p" } } },
	{ class = "UIAspectRatioConstraint", props = { { "AspectRatio", "p" }, { "AspectType", "en", "AspectType" }, { "DominantAxis", "en", "DominantAxis" } } },
	{ class = "UISizeConstraint", props = { { "MaxSize", "v2" }, { "MinSize", "v2" } } },
	{ class = "UITextSizeConstraint", props = { { "MaxTextSize", "p" }, { "MinTextSize", "p" } } },
	{ class = "UIScale", props = { { "Scale", "p" } } },
	{ class = "UIListLayout", props = {
		{ "Padding", "u1" }, { "FillDirection", "en", "FillDirection" }, { "HorizontalAlignment", "en", "HorizontalAlignment" },
		{ "VerticalAlignment", "en", "VerticalAlignment" }, { "SortOrder", "en", "SortOrder" }, { "Wraps", "p" },
	}},
	{ class = "UIGridLayout", props = {
		{ "CellSize", "u2" }, { "CellPadding", "u2" }, { "FillDirection", "en", "FillDirection" },
		{ "HorizontalAlignment", "en", "HorizontalAlignment" }, { "VerticalAlignment", "en", "VerticalAlignment" }, { "SortOrder", "en", "SortOrder" },
	}},
	{ class = "UIPadding", props = { { "PaddingTop", "u1" }, { "PaddingBottom", "u1" }, { "PaddingLeft", "u1" }, { "PaddingRight", "u1" } } },
}

local SPECS_BY_CLASS, DEFAULT_TEMPLATES = {}, {}

local function getSpecsForInstance(inst)
	local cls = inst.ClassName
	local cached = SPECS_BY_CLASS[cls]
	if cached then return cached end
	local list = {}
	for _, spec in ipairs(CLASS_SPECS) do
		if inst:IsA(spec.class) then table.insert(list, spec) end
	end
	SPECS_BY_CLASS[cls] = list
	return list
end

local function getDefaultTemplate(className)
	local cached = DEFAULT_TEMPLATES[className]
	if cached == false then return nil end
	if cached then return cached end
	local ok, tpl = pcall(Instance.new, className)
	if ok and tpl then
		pcall(function() tpl.Archivable = false end)
		DEFAULT_TEMPLATES[className] = tpl
		return tpl
	end
	DEFAULT_TEMPLATES[className] = false
	return nil
end

local function valuesEqual(a, b)
	if type(a) == "number" and type(b) == "number" then
		return math.abs(a - b) < 1e-5
	end
	local ok, eq = pcall(function() return a == b end)
	return ok and eq == true
end

local ALLOWED_CLASSES = {
	Part = true, MeshPart = true, WedgePart = true, CornerWedgePart = true, TrussPart = true,
	SpawnLocation = true, Seat = true, VehicleSeat = true, SurfaceAppearance = true, MaterialVariant = true, Clouds = true,
	Model = true, Folder = true, Configuration = true, Tool = true, Attachment = true, SpecialMesh = true,
	Decal = true, Texture = true, Highlight = true, ClickDetector = true, ProximityPrompt = true, PathfindingModifier = true,
	Team = true, TextChatCommand = true, TextChannel = true,
	WeldConstraint = true, Weld = true, Motor6D = true, NoCollisionConstraint = true,
	HingeConstraint = true, PrismaticConstraint = true, BallSocketConstraint = true, RopeConstraint = true,
	SpringConstraint = true, AlignPosition = true, AlignOrientation = true, LinearVelocity = true, VectorForce = true,
	Humanoid = true, HumanoidDescription = true, Animator = true,
	Shirt = true, Pants = true, ShirtGraphic = true, BodyColors = true, Animation = true, Accessory = true,
	PointLight = true, SpotLight = true, SurfaceLight = true, Fire = true, Smoke = true, Sparkles = true, ForceField = true,
	ParticleEmitter = true, Beam = true, Trail = true,
	Sky = true, Atmosphere = true, BloomEffect = true, BlurEffect = true, SunRaysEffect = true, DepthOfFieldEffect = true, ColorCorrectionEffect = true,
	Sound = true, SoundGroup = true, ReverbSoundEffect = true, EqualizerSoundEffect = true, EchoSoundEffect = true,
	PitchShiftSoundEffect = true, DistortionSoundEffect = true, CompressorSoundEffect = true, ChorusSoundEffect = true, FlangeSoundEffect = true, TremoloSoundEffect = true,
	Script = true, LocalScript = true, ModuleScript = true,
	RemoteEvent = true, RemoteFunction = true, UnreliableRemoteEvent = true, BindableEvent = true, BindableFunction = true,
	StringValue = true, IntValue = true, NumberValue = true, BoolValue = true,
	ObjectValue = true, Color3Value = true, Vector3Value = true, CFrameValue = true, BrickColorValue = true,
	ScreenGui = true, BillboardGui = true, SurfaceGui = true, Frame = true, ScrollingFrame = true, CanvasGroup = true, ViewportFrame = true,
	TextLabel = true, TextButton = true, TextBox = true, ImageLabel = true, ImageButton = true,
	UICorner = true, UIStroke = true, UIGradient = true, UIAspectRatioConstraint = true, UISizeConstraint = true, UITextSizeConstraint = true,
	UIScale = true, UIListLayout = true, UIGridLayout = true, UIPadding = true,
}

local SYNC_PROPS = { Parent = true, Name = true, Position = true, Orientation = true, BrickColor = true, Source = true, Disabled = true }
for _, spec in ipairs(CLASS_SPECS) do
	for _, p in ipairs(spec.props) do SYNC_PROPS[p[1]] = true end
end

local LIGHTING_SPEC = {
	{ "ClockTime", "p" }, { "Brightness", "p" }, { "Ambient", "c3" }, { "OutdoorAmbient", "c3" },
	{ "FogStart", "p" }, { "FogEnd", "p" }, { "FogColor", "c3" }, { "GlobalShadows", "p" },
	{ "ExposureCompensation", "p" }, { "GeographicLatitude", "p" }, { "ShadowSoftness", "p" },
	{ "EnvironmentDiffuseScale", "p" }, { "EnvironmentSpecularScale", "p" },
	{ "ColorShift_Top", "c3" }, { "ColorShift_Bottom", "c3" }, { "Technology", "en", "Technology" },
}
local LIGHTING_WATCH = { TimeOfDay = true }
for _, p in ipairs(LIGHTING_SPEC) do LIGHTING_WATCH[p[1]] = true end

local STARTER_PLAYER_SPEC = {
	{ "CharacterUseJumpPower", "p" }, { "CharacterWalkSpeed", "p" }, { "CharacterJumpPower", "p" },
	{ "CharacterJumpHeight", "p" }, { "CharacterMaxSlopeAngle", "p" },
	{ "CameraMaxZoomDistance", "p" }, { "CameraMinZoomDistance", "p" },
	{ "CameraMode", "en", "CameraMode" }, { "DevCameraOcclusionMode", "en", "DevCameraOcclusionMode" },
	{ "AutoJumpEnabled", "p" }, { "EnableMouseLockOption", "p" }, { "LoadCharacterAppearance", "p" },
}
local STARTER_PLAYER_WATCH = {}
for _, p in ipairs(STARTER_PLAYER_SPEC) do STARTER_PLAYER_WATCH[p[1]] = true end

local WORKSPACE_SVC_SPEC = {
	{ "Gravity", "p" }, { "FallenPartsDestroyHeight", "p" }, { "AirDensity", "p" }, { "GlobalWind", "v3" },
}
local WORKSPACE_SVC_WATCH = {}
for _, p in ipairs(WORKSPACE_SVC_SPEC) do WORKSPACE_SVC_WATCH[p[1]] = true end

local TERRAIN_SVC_SPEC = {
	{ "WaterColor", "c3" }, { "WaterReflectance", "p" }, { "WaterTransparency", "p" },
	{ "WaterWaveSize", "p" }, { "WaterWaveSpeed", "p" }, { "Decoration", "p" },
}
local TERRAIN_SVC_WATCH = {}
for _, p in ipairs(TERRAIN_SVC_SPEC) do TERRAIN_SVC_WATCH[p[1]] = true end

-- ===================== СОСТОЯНИЕ И НАСТРОЙКИ =====================
local THEME = {
	Bg = Color3.fromRGB(18, 19, 24), Surface = Color3.fromRGB(26, 28, 36), SurfaceHover = Color3.fromRGB(34, 37, 48),
	BubbleMine = Color3.fromRGB(30, 54, 92), BubbleMineStroke = Color3.fromRGB(52, 92, 152),
	Input = Color3.fromRGB(21, 22, 29), Border = Color3.fromRGB(43, 47, 61), Accent = Color3.fromRGB(59, 130, 246),
	Danger = Color3.fromRGB(220, 62, 68), Success = Color3.fromRGB(34, 197, 94), Warning = Color3.fromRGB(245, 158, 11),
	Text = Color3.fromRGB(241, 245, 249), TextMuted = Color3.fromRGB(142, 152, 172),
}

local MAX_CHUNK_ITEMS, MAX_CHUNK_BYTES, MAX_RETRY_BATCH = 400, 700000, 1000

local defaultNick = "Dev_" .. tostring(math.random(100, 999))
local localUid = getLocalUserId()
if localUid > 0 then pcall(function() defaultNick = Players:GetNameFromUserIdAsync(localUid) end) end
local savedNick = loadSetting("MiniTC_Nick", defaultNick)
local cIdx = ((tonumber(loadSetting("MiniTC_ColorIdx", math.random(1, #PEER_PALETTE))) or 1) - 1) % #PEER_PALETTE + 1

local S = {
	clientId = HttpService:GenerateGUID(false),
	userId = localUid,
	colorIdx = cIdx,
	myColor = PEER_PALETTE[cIdx],
	serverUrl = loadSetting("MiniTC_Url", "http://127.0.0.1:34872"),
	showCursors = loadSetting("MiniTC_Cursors", true) ~= false,
	scriptLock = loadSetting("MiniTC_Lock", true) ~= false,
	syncServices = loadSetting("MiniTC_Lighting", true) ~= false,
	syncTerrain = loadSetting("MiniTC_Terrain", true) ~= false,
	teamTest = loadSetting("MiniTC_TeamTest", true) ~= false,

	connected = false, isConnecting = false, awaitingConflict = false, pendingConnect = nil,
	isBusy = false, remoteApplyDepth = 0, serviceGuardUntil = 0,
	serverEpoch = 0, lastSeq = 0, lastChatSeq = 0, lastTodosSeq = 0, lastHistorySeq = 0,
	unreadChat = 0, currentTab = "sync", archiveSubTab = "backups",
	teamTestActive = false, testCount = 0, spectatingPeerId = nil, consecutiveErrors = 0,
	terrainScanAt = 0, lastTerrainBounds = "", lastCamHash = "", renderBound = false,

	idToInstance = {}, instanceConns = {}, rootConnections = {},
	remoteGuard = setmetatable({}, { __mode = "k" }),
	lastTagsCache = setmetatable({}, { __mode = "k" }),
	pendingUpserts = {}, pendingDeletes = {}, pendingLinks = {}, failedBatch = {},
	terrainChunkHashes = {}, meshCache = {},
	pendingLighting = false, pendingStarterPlayer = false, pendingTerrainSvc = false, pendingWorkspace = false,
	remoteLocks = {}, latestPeersById = {}, avatarIdCache = {},
	lastTeamFp = "", chatMsgCount = 0,
	visualsFolder = nil, peerVisuals = {},
}

if S.userId == 0 and savedNick ~= "" then
	task.spawn(function()
		local ok, uid = pcall(function() return Players:GetUserIdFromNameAsync(savedNick) end)
		if ok and type(uid) == "number" and uid > 0 then S.userId = uid end
	end)
end

local UI = {}
local httpRequest, refreshBackupsUI, pullSnapshot, uploadFullScene, flushPendingChanges, renderTodosList, renderHistoryList, setSpectatingPeer, disconnectAll, finishConnect

-- ===================== АВТОЗАЩИТА СОХРАНЕНИЯ И ПУБЛИКАЦИИ =====================
local function beginHistoryRecording(tag)
	local ok, recId = pcall(function()
		return ChangeHistoryService:TryBeginRecording("MiniTC_" .. tostring(tag), PLUGIN_NAME .. ": " .. tostring(tag))
	end)
	return (ok and recId) and recId or nil
end

local function finishHistoryRecording(recId, fallbackName, commit)
	if recId then
		local op = (commit == false) and Enum.FinishRecordingOperation.Cancel or Enum.FinishRecordingOperation.Commit
		pcall(function() ChangeHistoryService:FinishRecording(recId, op) end)
	elseif commit ~= false and fallbackName then
		pcall(function() ChangeHistoryService:SetWaypoint("MiniTC_" .. tostring(fallbackName)) end)
	end
end

local function isTempPluginObject(inst)
	if not inst then return true end
	local n = inst.Name
	if n == "_MiniTC_Visuals" or n == "_MiniTC_TeamTest" then return true end
	local cam = workspace.CurrentCamera
	if cam and (inst == cam or inst:IsDescendantOf(cam)) then return true end
	local tt = workspace:FindFirstChild("_MiniTC_TeamTest")
	if tt and inst:IsDescendantOf(tt) then return true end
	return false
end

local function isProtectedSystemObject(inst)
	if not inst then return true end
	if TextChatService and inst:IsDescendantOf(TextChatService) then
		if inst.Parent == TextChatService and TEXTCHAT_BUILTINS[inst.Name] then return true end
		if inst:IsA("TextChannel") and (inst.Name == "RBXGeneral" or inst.Name == "RBXSystem") then return true end
		if inst:IsA("TextChatCommand") and string.sub(inst.Name, 1, 3) == "RBX" then return true end
	end
	return false
end

local function ensureArchivable(inst)
	if not inst or isTempPluginObject(inst) then return false end
	if not inst.Archivable then
		S.remoteGuard[inst] = os.clock() + 0.25
		return pcall(function() inst.Archivable = true end)
	end
	return false
end

local function sweepSceneArchivable(sliceBudget)
	local fixed, tSlice, budget = 0, os.clock(), sliceBudget or 0.008
	if ensureArchivable(Terrain) then fixed += 1 end
	for _, root in ipairs(ROOT_LIST) do
		if ensureArchivable(root) then fixed += 1 end
		for _, desc in ipairs(root:GetDescendants()) do
			if not desc.Archivable and not isTempPluginObject(desc) then
				if pcall(function() desc.Archivable = true end) then fixed += 1 end
			end
			if os.clock() - tSlice > budget then task.wait(); tSlice = os.clock() end
		end
	end
	return fixed
end

local function autoFixSceneArchivable()
	if S.isBusy then return end
	local toFix, tSlice = {}, os.clock()
	if not Terrain.Archivable then table.insert(toFix, Terrain) end
	for _, root in ipairs(ROOT_LIST) do
		if not root.Archivable then table.insert(toFix, root) end
		for _, desc in ipairs(root:GetDescendants()) do
			if not desc.Archivable and not isTempPluginObject(desc) then
				table.insert(toFix, desc)
			end
			if os.clock() - tSlice > 0.005 then task.wait(); tSlice = os.clock() end
		end
	end
	if #toFix == 0 or S.isBusy then return end
	local recId = beginHistoryRecording("AutoArchivable")
	local fixed = 0
	pcall(function()
		for _, inst in ipairs(toFix) do
			if inst and inst.Parent and not inst.Archivable and not isTempPluginObject(inst) then
				S.remoteGuard[inst] = os.clock() + 0.25
				if pcall(function() inst.Archivable = true end) then fixed += 1 end
			end
		end
	end)
	finishHistoryRecording(recId, "AutoArchivable", fixed > 0)
end

local function isDefaultBaseplatePart(d)
	if d.Parent == workspace and (d.Name == "Baseplate" or d.Name == "SpawnLocation") then return true end
	if (d:IsA("Texture") or d:IsA("Decal")) and d.Parent and d.Parent.Parent == workspace
		and (d.Parent.Name == "Baseplate" or d.Parent.Name == "SpawnLocation") then
		return true
	end
	return false
end

local function inspectSceneState(serverItems)
	local serverRealCount = 0
	if type(serverItems) == "table" then
		for _, it in ipairs(serverItems) do
			if it.id and string.sub(it.id, 1, 8) ~= "SERVICE:" then serverRealCount += 1 end
		end
	end

	local ext = Terrain.MaxExtents
	local hasTerrain = (ext.Min.X < ext.Max.X and ext.Min.Y < ext.Max.Y and ext.Min.Z < ext.Max.Z)
	local customCount, totalLocal, tSlice = 0, 0, os.clock()

	for _, root in ipairs(ROOT_LIST) do
		if root ~= Lighting then
			for _, d in ipairs(root:GetDescendants()) do
				if not isTempPluginObject(d) and not isProtectedSystemObject(d) and d ~= Terrain and not ROOT_KEY_MAP[d] then
					if ALLOWED_CLASSES[d.ClassName] or d:IsA("BasePart") then
						totalLocal += 1
						if not isDefaultBaseplatePart(d) then customCount += 1 end
					end
				end
				if os.clock() - tSlice > 0.01 then task.wait(); tSlice = os.clock() end
			end
		end
	end

	return {
		customCount = customCount,
		totalLocal = totalLocal,
		hasTerrain = hasTerrain,
		serverRealCount = serverRealCount,
		hasLocalMap = (customCount > 0 or hasTerrain),
	}
end

-- ===================== ПОСТРОЕНИЕ UI =====================
local function addCorner(p, r) local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 7); c.Parent = p; return c end
local function addStroke(p, col, th) local s = Instance.new("UIStroke"); s.Color = col or THEME.Border; s.Thickness = th or 1; s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border; s.Parent = p; return s end
local function styleBox(box, isMono)
	box.BackgroundColor3 = THEME.Input; box.TextColor3 = THEME.Text; box.PlaceholderColor3 = Color3.fromRGB(95, 103, 122)
	box.Font = isMono and Enum.Font.Code or Enum.Font.Gotham; box.TextSize = 12; box.TextXAlignment = Enum.TextXAlignment.Left; box.ClearTextOnFocus = false
	addCorner(box, 7); local st = addStroke(box, THEME.Border, 1)
	local pd = Instance.new("UIPadding"); pd.PaddingLeft = UDim.new(0, 9); pd.PaddingRight = UDim.new(0, 9); pd.Parent = box
	box.Focused:Connect(function() st.Color = THEME.Accent end); box.FocusLost:Connect(function() st.Color = THEME.Border end)
end

local function createAvatarWidget(parent, sizePx, userId, name, col)
	local holder = Instance.new("Frame"); holder.Size = UDim2.new(0, sizePx, 0, sizePx); holder.BackgroundColor3 = col
	holder.BorderSizePixel = 0; holder.ClipsDescendants = true; holder.Parent = parent; addCorner(holder, sizePx); addStroke(holder, col, 1.2)
	local init = Instance.new("TextLabel"); init.Size = UDim2.fromScale(1, 1); init.BackgroundTransparency = 1
	init.Font = Enum.Font.GothamBold; init.TextSize = math.max(11, math.floor(sizePx * 0.45)); init.TextColor3 = Color3.new(1, 1, 1)
	init.Text = string.upper(string.sub(name or "D", 1, 1)); init.Parent = holder
	local img = Instance.new("ImageLabel"); img.Size = UDim2.fromScale(1, 1); img.BackgroundTransparency = 1; img.ScaleType = Enum.ScaleType.Crop
	img.Image = ""; img.Parent = holder; addCorner(img, sizePx)

	local uid = tonumber(userId) or 0
	if uid > 0 then img.Image = getAvatarThumb(uid)
	elseif name and name ~= "" then
		local cached = S.avatarIdCache[name]
		if cached ~= nil then if cached > 0 then img.Image = getAvatarThumb(cached) end
		else
			task.spawn(function()
				local ok, r = pcall(function() return Players:GetUserIdFromNameAsync(name) end)
				local fid = (ok and type(r) == "number" and r > 0) and r or 0
				S.avatarIdCache[name] = fid
				if fid > 0 and img and img.Parent then img.Image = getAvatarThumb(fid) end
			end)
		end
	end
	return holder
end

local function setStatus(text, dotColor)
	UI.statusText.Text = text
	if dotColor then UI.statusDot.BackgroundColor3 = dotColor end
end

local function setLockBanner(text, isWarn)
	if not text or text == "" then UI.infoBanner.Visible = false; return end
	UI.infoBanner.Visible = true; UI.infoLabel.Text = text
	UI.infoBanner.BackgroundColor3 = isWarn and Color3.fromRGB(52, 26, 30) or Color3.fromRGB(24, 38, 56)
	UI.infoStroke.Color = isWarn and THEME.Danger or THEME.Accent
	UI.infoLabel.TextColor3 = isWarn and Color3.fromRGB(252, 165, 165) or Color3.fromRGB(165, 205, 255)
end

local function refreshTeamTestCard()
	if S.teamTestActive or S.testCount > 0 then
		UI.teamTestStroke.Color = THEME.Success; UI.ttSub.TextColor3 = THEME.Success
		UI.ttSub.Text = S.testCount > 0 and ("В игре: " .. tostring(S.testCount) .. " · жмите F5") or "Активен · нажмите Play (F5)"
		UI.teamTestBtn.Text = "Стоп"; UI.teamTestBtn.BackgroundColor3 = THEME.SurfaceHover
	else
		UI.teamTestStroke.Color = THEME.Border; UI.ttSub.TextColor3 = THEME.TextMuted
		UI.ttSub.Text = "Аватары друзей в Play (F5)"; UI.teamTestBtn.Text = "Позвать"; UI.teamTestBtn.BackgroundColor3 = Color3.fromRGB(30, 128, 74)
	end
end

local function refreshPagesTopOffset()
	local active = S.spectatingPeerId ~= nil
	UI.specBar.Visible = active
	local topY = active and 120 or 86
	local hOff = active and -130 or -96
	for _, p in ipairs({ UI.pageSync, UI.pageChat, UI.pageTeam, UI.pageTodo, UI.pageArch }) do
		p.Position = UDim2.new(0, 12, 0, topY)
		p.Size = UDim2.new(1, -24, 1, hOff)
	end
end

local function styleChoiceCard(hasLocalMap)
	if hasLocalMap then
		UI.conflictUploadBtn.BackgroundColor3 = THEME.Accent; UI.conflictUploadBtn.TextColor3 = Color3.new(1, 1, 1); UI.conflictUploadStroke.Color = THEME.Accent
		UI.conflictDownloadBtn.BackgroundColor3 = THEME.SurfaceHover; UI.conflictDownloadBtn.TextColor3 = THEME.Text; UI.conflictDownloadStroke.Color = THEME.Border
	else
		UI.conflictDownloadBtn.BackgroundColor3 = THEME.Accent; UI.conflictDownloadBtn.TextColor3 = Color3.new(1, 1, 1); UI.conflictDownloadStroke.Color = THEME.Accent
		UI.conflictUploadBtn.BackgroundColor3 = THEME.SurfaceHover; UI.conflictUploadBtn.TextColor3 = THEME.Text; UI.conflictUploadStroke.Color = THEME.Border
	end
end

local function buildUI()
	local toolbar = plugin:CreateToolbar(PLUGIN_NAME)
	local toggleBtn = toolbar:CreateButton(PLUGIN_NAME, "Открыть " .. PLUGIN_NAME .. " " .. PLUGIN_VERSION, PLUGIN_ICON)
	local widget = plugin:CreateDockWidgetPluginGui("MiniTeamCreateWidgetV10", DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 340, 500, 305, 360))
	widget.Title = PLUGIN_NAME
	toggleBtn.Click:Connect(function() widget.Enabled = not widget.Enabled end)

	local root = Instance.new("Frame"); root.Size = UDim2.fromScale(1, 1); root.BackgroundColor3 = THEME.Bg; root.BorderSizePixel = 0; root.Parent = widget

	-- Шапка
	local header = Instance.new("Frame"); header.Size = UDim2.new(1, -24, 0, 28); header.Position = UDim2.new(0, 12, 0, 10); header.BackgroundTransparency = 1; header.Parent = root
	UI.statusDot = Instance.new("Frame"); UI.statusDot.Size = UDim2.new(0, 8, 0, 8); UI.statusDot.Position = UDim2.new(0, 0, 0.5, -4); UI.statusDot.BackgroundColor3 = THEME.TextMuted; UI.statusDot.BorderSizePixel = 0; UI.statusDot.Parent = header; addCorner(UI.statusDot, 4)
	UI.statusText = Instance.new("TextLabel"); UI.statusText.Size = UDim2.new(1, -72, 1, 0); UI.statusText.Position = UDim2.new(0, 14, 0, 0); UI.statusText.BackgroundTransparency = 1; UI.statusText.Font = Enum.Font.GothamMedium; UI.statusText.TextSize = 12; UI.statusText.TextColor3 = THEME.Text; UI.statusText.TextXAlignment = Enum.TextXAlignment.Left; UI.statusText.TextTruncate = Enum.TextTruncate.AtEnd; UI.statusText.Text = "Отключено"; UI.statusText.Parent = header
	UI.pingBadge = Instance.new("TextLabel"); UI.pingBadge.Size = UDim2.new(0, 54, 0, 22); UI.pingBadge.Position = UDim2.new(1, -54, 0.5, -11); UI.pingBadge.BackgroundColor3 = THEME.Surface; UI.pingBadge.Font = Enum.Font.Code; UI.pingBadge.TextSize = 11; UI.pingBadge.TextColor3 = THEME.TextMuted; UI.pingBadge.Text = PLUGIN_VERSION; UI.pingBadge.Parent = header; addCorner(UI.pingBadge, 5); addStroke(UI.pingBadge, THEME.Border, 1)

	-- Вкладки
	local tabTrack = Instance.new("Frame"); tabTrack.Size = UDim2.new(1, -24, 0, 32); tabTrack.Position = UDim2.new(0, 12, 0, 44); tabTrack.BackgroundColor3 = THEME.Surface; tabTrack.BorderSizePixel = 0; tabTrack.Parent = root; addCorner(tabTrack, 8); addStroke(tabTrack, THEME.Border, 1)
	local tp = Instance.new("UIPadding"); tp.PaddingTop = UDim.new(0, 3); tp.PaddingBottom = UDim.new(0, 3); tp.PaddingLeft = UDim.new(0, 3); tp.PaddingRight = UDim.new(0, 3); tp.Parent = tabTrack

	local function makeTab(idx, title)
		local b = Instance.new("TextButton"); b.Size = UDim2.new(0.2, 0, 1, 0); b.Position = UDim2.new((idx - 1) * 0.2, 0, 0, 0); b.BackgroundTransparency = 1; b.BackgroundColor3 = THEME.Accent; b.BorderSizePixel = 0; b.AutoButtonColor = false; b.Font = Enum.Font.GothamMedium; b.TextSize = 11; b.TextColor3 = THEME.TextMuted; b.Text = title; b.Parent = tabTrack; addCorner(b, 6); return b
	end
	UI.tabSync, UI.tabChat, UI.tabTeam, UI.tabTodo, UI.tabArch = makeTab(1, "Обзор"), makeTab(2, "Чат"), makeTab(3, "Люди"), makeTab(4, "Дела"), makeTab(5, "Архив")

	-- Полоска активной слежки
	UI.specBar = Instance.new("Frame"); UI.specBar.Size = UDim2.new(1, -24, 0, 28); UI.specBar.Position = UDim2.new(0, 12, 0, 84); UI.specBar.BackgroundColor3 = Color3.fromRGB(24, 42, 72); UI.specBar.Visible = false; UI.specBar.Parent = root; addCorner(UI.specBar, 7); addStroke(UI.specBar, THEME.Accent, 1)
	UI.specLabel = Instance.new("TextLabel"); UI.specLabel.Size = UDim2.new(1, -66, 1, 0); UI.specLabel.Position = UDim2.new(0, 10, 0, 0); UI.specLabel.BackgroundTransparency = 1; UI.specLabel.Font = Enum.Font.GothamBold; UI.specLabel.TextSize = 11; UI.specLabel.TextColor3 = Color3.fromRGB(185, 215, 255); UI.specLabel.TextXAlignment = Enum.TextXAlignment.Left; UI.specLabel.TextTruncate = Enum.TextTruncate.AtEnd; UI.specLabel.Text = "Слежка"; UI.specLabel.Parent = UI.specBar
	local specStopBtn = Instance.new("TextButton"); specStopBtn.Size = UDim2.new(0, 50, 0, 20); specStopBtn.Position = UDim2.new(1, -55, 0.5, -10); specStopBtn.BackgroundColor3 = THEME.Danger; specStopBtn.TextColor3 = Color3.new(1, 1, 1); specStopBtn.Font = Enum.Font.GothamBold; specStopBtn.TextSize = 10; specStopBtn.Text = "Стоп"; specStopBtn.Parent = UI.specBar; addCorner(specStopBtn, 5)
	specStopBtn.MouseButton1Click:Connect(function() if setSpectatingPeer then setSpectatingPeer(nil) end end)

	local function makePage(scr)
		local p = Instance.new(scr and "ScrollingFrame" or "Frame"); p.Size = UDim2.new(1, -24, 1, -96); p.Position = UDim2.new(0, 12, 0, 86); p.BackgroundTransparency = 1; p.BorderSizePixel = 0; p.Visible = false
		if scr then p.ScrollBarThickness = 3; p.ScrollBarImageColor3 = THEME.Border; p.AutomaticCanvasSize = Enum.AutomaticSize.Y; p.CanvasSize = UDim2.new(0, 0, 0, 0) end
		p.Parent = root; return p
	end
	UI.pageSync, UI.pageChat, UI.pageTeam, UI.pageTodo, UI.pageArch = makePage(true), makePage(false), makePage(false), makePage(false), makePage(false)
	local sp = Instance.new("UIPadding"); sp.PaddingTop = UDim.new(0, 1); sp.PaddingBottom = UDim.new(0, 10); sp.PaddingLeft = UDim.new(0, 1); sp.PaddingRight = UDim.new(0, 1); sp.Parent = UI.pageSync

	local function styleTab(btn, act) btn.BackgroundTransparency = act and 0 or 1; btn.TextColor3 = act and Color3.new(1, 1, 1) or THEME.TextMuted; btn.Font = act and Enum.Font.GothamBold or Enum.Font.GothamMedium end
	local function switchTab(name)
		S.currentTab = name
		UI.pageSync.Visible = (name == "sync"); UI.pageChat.Visible = (name == "chat"); UI.pageTeam.Visible = (name == "team"); UI.pageTodo.Visible = (name == "todo"); UI.pageArch.Visible = (name == "arch")
		styleTab(UI.tabSync, name == "sync"); styleTab(UI.tabChat, name == "chat"); styleTab(UI.tabTeam, name == "team"); styleTab(UI.tabTodo, name == "todo"); styleTab(UI.tabArch, name == "arch")
		if name == "chat" then S.unreadChat = 0; UI.tabChat.Text = "Чат"
		elseif name == "arch" and S.archiveSubTab == "backups" and S.connected and refreshBackupsUI then task.spawn(refreshBackupsUI) end
	end
	UI.switchTab = switchTab
	UI.tabSync.MouseButton1Click:Connect(function() switchTab("sync") end)
	UI.tabChat.MouseButton1Click:Connect(function() switchTab("chat") end)
	UI.tabTeam.MouseButton1Click:Connect(function() switchTab("team") end)
	UI.tabTodo.MouseButton1Click:Connect(function() switchTab("todo") end)
	UI.tabArch.MouseButton1Click:Connect(function() switchTab("arch") end)

	-- Вкладка 1: Обзор
	local sl = Instance.new("UIListLayout"); sl.Padding = UDim.new(0, 9); sl.SortOrder = Enum.SortOrder.LayoutOrder; sl.Parent = UI.pageSync

	local urlWrap = Instance.new("Frame"); urlWrap.Size = UDim2.new(1, 0, 0, 46); urlWrap.BackgroundTransparency = 1; urlWrap.LayoutOrder = 1; urlWrap.Parent = UI.pageSync
	local urlLbl = Instance.new("TextLabel"); urlLbl.Size = UDim2.new(1, 0, 0, 15); urlLbl.BackgroundTransparency = 1; urlLbl.Font = Enum.Font.GothamMedium; urlLbl.TextSize = 11; urlLbl.TextColor3 = THEME.TextMuted; urlLbl.TextXAlignment = Enum.TextXAlignment.Left; urlLbl.Text = "Адрес сервера"; urlLbl.Parent = urlWrap
	UI.urlBox = Instance.new("TextBox"); UI.urlBox.Size = UDim2.new(1, 0, 0, 29); UI.urlBox.Position = UDim2.new(0, 0, 0, 17); UI.urlBox.Text = S.serverUrl; UI.urlBox.PlaceholderText = "http://IP:34872"; UI.urlBox.Parent = urlWrap; styleBox(UI.urlBox, true)

	local nickWrap = Instance.new("Frame"); nickWrap.Size = UDim2.new(1, 0, 0, 46); nickWrap.BackgroundTransparency = 1; nickWrap.LayoutOrder = 2; nickWrap.Parent = UI.pageSync
	local nickLbl = Instance.new("TextLabel"); nickLbl.Size = UDim2.new(1, 0, 0, 15); nickLbl.BackgroundTransparency = 1; nickLbl.Font = Enum.Font.GothamMedium; nickLbl.TextSize = 11; nickLbl.TextColor3 = THEME.TextMuted; nickLbl.TextXAlignment = Enum.TextXAlignment.Left; nickLbl.Text = "Ник и цвет"; nickLbl.Parent = nickWrap
	UI.nickBox = Instance.new("TextBox"); UI.nickBox.Size = UDim2.new(1, -36, 0, 29); UI.nickBox.Position = UDim2.new(0, 0, 0, 17); UI.nickBox.Text = savedNick; UI.nickBox.PlaceholderText = "Ваш ник"; UI.nickBox.Parent = nickWrap; styleBox(UI.nickBox, false)
	local cBtn = Instance.new("TextButton"); cBtn.Size = UDim2.new(0, 29, 0, 29); cBtn.Position = UDim2.new(1, -29, 0, 17); cBtn.BackgroundColor3 = Color3.new(S.myColor[1], S.myColor[2], S.myColor[3]); cBtn.Text = ""; cBtn.AutoButtonColor = false; cBtn.Parent = nickWrap; addCorner(cBtn, 7); addStroke(cBtn, THEME.Border, 1)
	cBtn.MouseButton1Click:Connect(function()
		S.colorIdx = (S.colorIdx % #PEER_PALETTE) + 1; S.myColor = PEER_PALETTE[S.colorIdx]
		cBtn.BackgroundColor3 = Color3.new(S.myColor[1], S.myColor[2], S.myColor[3]); saveSetting("MiniTC_ColorIdx", S.colorIdx)
	end)

	UI.connectBtn = Instance.new("TextButton"); UI.connectBtn.Size = UDim2.new(1, 0, 0, 34); UI.connectBtn.BackgroundColor3 = THEME.Accent; UI.connectBtn.TextColor3 = Color3.new(1, 1, 1); UI.connectBtn.Font = Enum.Font.GothamBold; UI.connectBtn.TextSize = 13; UI.connectBtn.Text = "Подключиться"; UI.connectBtn.LayoutOrder = 3; UI.connectBtn.Parent = UI.pageSync; addCorner(UI.connectBtn, 8)

	-- Карточка выбора карты при подключении
	UI.conflictCard = Instance.new("Frame"); UI.conflictCard.Size = UDim2.new(1, 0, 0, 126); UI.conflictCard.BackgroundColor3 = Color3.fromRGB(36, 32, 22); UI.conflictCard.Visible = false; UI.conflictCard.LayoutOrder = 4; UI.conflictCard.Parent = UI.pageSync; addCorner(UI.conflictCard, 8); addStroke(UI.conflictCard, THEME.Warning, 1.4)
	UI.conflictTitle = Instance.new("TextLabel"); UI.conflictTitle.Size = UDim2.new(1, -20, 0, 16); UI.conflictTitle.Position = UDim2.new(0, 10, 0, 8); UI.conflictTitle.BackgroundTransparency = 1; UI.conflictTitle.Font = Enum.Font.GothamBold; UI.conflictTitle.TextSize = 12; UI.conflictTitle.TextColor3 = Color3.fromRGB(253, 224, 140); UI.conflictTitle.TextXAlignment = Enum.TextXAlignment.Left; UI.conflictTitle.Text = "Выберите карту"; UI.conflictTitle.Parent = UI.conflictCard
	UI.conflictDesc = Instance.new("TextLabel"); UI.conflictDesc.Size = UDim2.new(1, -20, 0, 28); UI.conflictDesc.Position = UDim2.new(0, 10, 0, 26); UI.conflictDesc.BackgroundTransparency = 1; UI.conflictDesc.Font = Enum.Font.Gotham; UI.conflictDesc.TextSize = 11; UI.conflictDesc.TextColor3 = THEME.Text; UI.conflictDesc.TextWrapped = true; UI.conflictDesc.TextXAlignment = Enum.TextXAlignment.Left; UI.conflictDesc.TextYAlignment = Enum.TextYAlignment.Top; UI.conflictDesc.Text = ""; UI.conflictDesc.Parent = UI.conflictCard
	UI.conflictUploadBtn = Instance.new("TextButton"); UI.conflictUploadBtn.Size = UDim2.new(1, -20, 0, 26); UI.conflictUploadBtn.Position = UDim2.new(0, 10, 0, 58); UI.conflictUploadBtn.BackgroundColor3 = THEME.Accent; UI.conflictUploadBtn.TextColor3 = Color3.new(1, 1, 1); UI.conflictUploadBtn.Font = Enum.Font.GothamBold; UI.conflictUploadBtn.TextSize = 11; UI.conflictUploadBtn.Text = "Моя карта на сервер"; UI.conflictUploadBtn.Parent = UI.conflictCard; addCorner(UI.conflictUploadBtn, 6); UI.conflictUploadStroke = addStroke(UI.conflictUploadBtn, THEME.Accent, 1)
	UI.conflictDownloadBtn = Instance.new("TextButton"); UI.conflictDownloadBtn.Size = UDim2.new(0.62, -13, 0, 26); UI.conflictDownloadBtn.Position = UDim2.new(0, 10, 0, 90); UI.conflictDownloadBtn.BackgroundColor3 = THEME.SurfaceHover; UI.conflictDownloadBtn.TextColor3 = THEME.Text; UI.conflictDownloadBtn.Font = Enum.Font.GothamBold; UI.conflictDownloadBtn.TextSize = 11; UI.conflictDownloadBtn.Text = "Скачать с сервера"; UI.conflictDownloadBtn.Parent = UI.conflictCard; addCorner(UI.conflictDownloadBtn, 6); UI.conflictDownloadStroke = addStroke(UI.conflictDownloadBtn, THEME.Border, 1)
	UI.conflictCancelBtn = Instance.new("TextButton"); UI.conflictCancelBtn.Size = UDim2.new(0.38, -13, 0, 26); UI.conflictCancelBtn.Position = UDim2.new(0.62, 3, 0, 90); UI.conflictCancelBtn.BackgroundColor3 = Color3.fromRGB(64, 28, 32); UI.conflictCancelBtn.TextColor3 = Color3.fromRGB(252, 165, 165); UI.conflictCancelBtn.Font = Enum.Font.GothamBold; UI.conflictCancelBtn.TextSize = 11; UI.conflictCancelBtn.Text = "Отмена"; UI.conflictCancelBtn.Parent = UI.conflictCard; addCorner(UI.conflictCancelBtn, 6); addStroke(UI.conflictCancelBtn, THEME.Danger, 1)

	local ttCard = Instance.new("Frame"); ttCard.Size = UDim2.new(1, 0, 0, 46); ttCard.BackgroundColor3 = THEME.Surface; ttCard.LayoutOrder = 5; ttCard.Parent = UI.pageSync; addCorner(ttCard, 8); UI.teamTestStroke = addStroke(ttCard, THEME.Border, 1)
	local ttTitle = Instance.new("TextLabel"); ttTitle.Size = UDim2.new(1, -104, 0, 17); ttTitle.Position = UDim2.new(0, 12, 0, 6); ttTitle.BackgroundTransparency = 1; ttTitle.Font = Enum.Font.GothamBold; ttTitle.TextSize = 12; ttTitle.TextColor3 = THEME.Text; ttTitle.TextXAlignment = Enum.TextXAlignment.Left; ttTitle.Text = "Team Test"; ttTitle.Parent = ttCard
	UI.ttSub = Instance.new("TextLabel"); UI.ttSub.Size = UDim2.new(1, -104, 0, 15); UI.ttSub.Position = UDim2.new(0, 12, 0, 24); UI.ttSub.BackgroundTransparency = 1; UI.ttSub.Font = Enum.Font.Gotham; UI.ttSub.TextSize = 11; UI.ttSub.TextColor3 = THEME.TextMuted; UI.ttSub.TextXAlignment = Enum.TextXAlignment.Left; UI.ttSub.Text = "Аватары друзей в Play (F5)"; UI.ttSub.Parent = ttCard
	UI.teamTestBtn = Instance.new("TextButton"); UI.teamTestBtn.Size = UDim2.new(0, 82, 0, 26); UI.teamTestBtn.Position = UDim2.new(1, -92, 0.5, -13); UI.teamTestBtn.BackgroundColor3 = Color3.fromRGB(30, 128, 74); UI.teamTestBtn.TextColor3 = Color3.new(1, 1, 1); UI.teamTestBtn.Font = Enum.Font.GothamBold; UI.teamTestBtn.TextSize = 11; UI.teamTestBtn.Text = "Позвать"; UI.teamTestBtn.Parent = ttCard; addCorner(UI.teamTestBtn, 6)

	local sCard = Instance.new("Frame"); sCard.Size = UDim2.new(1, 0, 0, 160); sCard.BackgroundColor3 = THEME.Surface; sCard.LayoutOrder = 6; sCard.Parent = UI.pageSync; addCorner(sCard, 8); addStroke(sCard, THEME.Border, 1)
	local function addToggle(idx, title, initVal, onChange)
		local y = (idx - 1) * 32
		if idx > 1 then local d = Instance.new("Frame"); d.Size = UDim2.new(1, -24, 0, 1); d.Position = UDim2.new(0, 12, 0, y); d.BackgroundColor3 = THEME.Border; d.BorderSizePixel = 0; d.Parent = sCard end
		local row = Instance.new("TextButton"); row.Size = UDim2.new(1, 0, 0, 32); row.Position = UDim2.new(0, 0, 0, y); row.BackgroundTransparency = 1; row.Text = ""; row.Parent = sCard
		local lbl = Instance.new("TextLabel"); lbl.Size = UDim2.new(1, -58, 1, 0); lbl.Position = UDim2.new(0, 12, 0, 0); lbl.BackgroundTransparency = 1; lbl.Font = Enum.Font.Gotham; lbl.TextSize = 12; lbl.TextColor3 = THEME.Text; lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.Text = title; lbl.Parent = row
		local tr = Instance.new("Frame"); tr.Size = UDim2.new(0, 32, 0, 16); tr.Position = UDim2.new(1, -44, 0.5, -8); tr.BorderSizePixel = 0; tr.Parent = row; addCorner(tr, 8)
		local kn = Instance.new("Frame"); kn.Size = UDim2.new(0, 12, 0, 12); kn.BackgroundColor3 = Color3.new(1, 1, 1); kn.BorderSizePixel = 0; kn.Parent = tr; addCorner(kn, 6)
		local v = initVal
		local function draw() tr.BackgroundColor3 = v and THEME.Accent or Color3.fromRGB(55, 60, 76); kn.Position = v and UDim2.new(1, -14, 0.5, -6) or UDim2.new(0, 2, 0.5, -6) end
		draw()
		row.MouseButton1Click:Connect(function() v = not v; draw(); onChange(v) end)
	end
	addToggle(1, "3D-головы друзей", S.showCursors, function(v)
		S.showCursors = v; saveSetting("MiniTC_Cursors", v)
		if not v and S.visualsFolder then
			for _, pv in pairs(S.peerVisuals) do pv.destroyed = true end
			S.visualsFolder:ClearAllChildren(); table.clear(S.peerVisuals)
		end
	end)
	addToggle(2, "Блокировка скриптов", S.scriptLock, function(v) S.scriptLock = v; saveSetting("MiniTC_Lock", v) end)
	addToggle(3, "Lighting, Gravity, Player", S.syncServices, function(v) S.syncServices = v; saveSetting("MiniTC_Lighting", v); if not v then S.pendingLighting = false; S.pendingStarterPlayer = false; S.pendingWorkspace = false end end)
	addToggle(4, "Синхронизация Terrain", S.syncTerrain, function(v) S.syncTerrain = v; saveSetting("MiniTC_Terrain", v); if not v then S.terrainScanAt = 0; S.pendingTerrainSvc = false end end)
	addToggle(5, "Team Test в Play (F5)", S.teamTest, function(v) S.teamTest = v; saveSetting("MiniTC_TeamTest", v) end)

	UI.infoBanner = Instance.new("Frame"); UI.infoBanner.Size = UDim2.new(1, 0, 0, 30); UI.infoBanner.BackgroundColor3 = Color3.fromRGB(24, 38, 56); UI.infoBanner.Visible = false; UI.infoBanner.LayoutOrder = 7; UI.infoBanner.Parent = UI.pageSync; addCorner(UI.infoBanner, 7)
	UI.infoStroke = addStroke(UI.infoBanner, THEME.Accent, 1)
	UI.infoLabel = Instance.new("TextLabel"); UI.infoLabel.Size = UDim2.new(1, -16, 1, 0); UI.infoLabel.Position = UDim2.new(0, 8, 0, 0); UI.infoLabel.BackgroundTransparency = 1; UI.infoLabel.Font = Enum.Font.GothamMedium; UI.infoLabel.TextSize = 11; UI.infoLabel.TextColor3 = Color3.fromRGB(165, 205, 255); UI.infoLabel.TextXAlignment = Enum.TextXAlignment.Left; UI.infoLabel.TextTruncate = Enum.TextTruncate.AtEnd; UI.infoLabel.Parent = UI.infoBanner

	-- Вкладка 2: Чат
	UI.chatScroll = Instance.new("ScrollingFrame"); UI.chatScroll.Size = UDim2.new(1, 0, 1, -40); UI.chatScroll.BackgroundColor3 = Color3.fromRGB(21, 22, 29); UI.chatScroll.BorderSizePixel = 0; UI.chatScroll.ScrollBarThickness = 4; UI.chatScroll.ScrollBarImageColor3 = THEME.Border; UI.chatScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y; UI.chatScroll.CanvasSize = UDim2.new(0, 0, 0, 0); UI.chatScroll.Parent = UI.pageChat; addCorner(UI.chatScroll, 8); addStroke(UI.chatScroll, THEME.Border, 1)
	local cl = Instance.new("UIListLayout"); cl.Padding = UDim.new(0, 8); cl.SortOrder = Enum.SortOrder.LayoutOrder; cl.Parent = UI.chatScroll
	local cp = Instance.new("UIPadding"); cp.PaddingTop = UDim.new(0, 10); cp.PaddingBottom = UDim.new(0, 10); cp.PaddingLeft = UDim.new(0, 8); cp.PaddingRight = UDim.new(0, 8); cp.Parent = UI.chatScroll
	UI.chatEmpty = Instance.new("TextLabel"); UI.chatEmpty.Size = UDim2.new(1, 0, 0, 32); UI.chatEmpty.BackgroundTransparency = 1; UI.chatEmpty.Font = Enum.Font.Gotham; UI.chatEmpty.TextSize = 12; UI.chatEmpty.TextColor3 = THEME.TextMuted; UI.chatEmpty.Text = "Сообщений пока нет"; UI.chatEmpty.Parent = UI.chatScroll
	UI.chatInput = Instance.new("TextBox"); UI.chatInput.Size = UDim2.new(1, -40, 0, 32); UI.chatInput.Position = UDim2.new(0, 0, 1, -32); UI.chatInput.Text = ""; UI.chatInput.PlaceholderText = "Сообщение..."; UI.chatInput.Parent = UI.pageChat; styleBox(UI.chatInput, false)
	UI.chatSendBtn = Instance.new("TextButton"); UI.chatSendBtn.Size = UDim2.new(0, 32, 0, 32); UI.chatSendBtn.Position = UDim2.new(1, -32, 1, -32); UI.chatSendBtn.BackgroundColor3 = THEME.Accent; UI.chatSendBtn.TextColor3 = Color3.new(1, 1, 1); UI.chatSendBtn.Font = Enum.Font.GothamBold; UI.chatSendBtn.TextSize = 15; UI.chatSendBtn.Text = ">"; UI.chatSendBtn.Parent = UI.pageChat; addCorner(UI.chatSendBtn, 7)

	-- Вкладка 3: Люди
	UI.teamScroll = Instance.new("ScrollingFrame"); UI.teamScroll.Size = UDim2.fromScale(1, 1); UI.teamScroll.BackgroundTransparency = 1; UI.teamScroll.BorderSizePixel = 0; UI.teamScroll.ScrollBarThickness = 4; UI.teamScroll.ScrollBarImageColor3 = THEME.Border; UI.teamScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y; UI.teamScroll.CanvasSize = UDim2.new(0, 0, 0, 0); UI.teamScroll.Parent = UI.pageTeam
	local tl = Instance.new("UIListLayout"); tl.Padding = UDim.new(0, 8); tl.SortOrder = Enum.SortOrder.LayoutOrder; tl.Parent = UI.teamScroll
	UI.teamEmpty = Instance.new("TextLabel"); UI.teamEmpty.Size = UDim2.new(1, 0, 0, 44); UI.teamEmpty.BackgroundColor3 = THEME.Surface; UI.teamEmpty.Font = Enum.Font.Gotham; UI.teamEmpty.TextSize = 12; UI.teamEmpty.TextColor3 = THEME.TextMuted; UI.teamEmpty.Text = "Вы пока одни в сети"; UI.teamEmpty.Parent = UI.teamScroll; addCorner(UI.teamEmpty, 8); addStroke(UI.teamEmpty, THEME.Border, 1)

	-- Вкладка 4: Дела
	UI.todoInput = Instance.new("TextBox"); UI.todoInput.Size = UDim2.new(1, -40, 0, 32); UI.todoInput.Text = ""; UI.todoInput.PlaceholderText = "Новая задача..."; UI.todoInput.Parent = UI.pageTodo; styleBox(UI.todoInput, false)
	UI.todoAddBtn = Instance.new("TextButton"); UI.todoAddBtn.Size = UDim2.new(0, 32, 0, 32); UI.todoAddBtn.Position = UDim2.new(1, -32, 0, 0); UI.todoAddBtn.BackgroundColor3 = THEME.Accent; UI.todoAddBtn.TextColor3 = Color3.new(1, 1, 1); UI.todoAddBtn.Font = Enum.Font.GothamBold; UI.todoAddBtn.TextSize = 16; UI.todoAddBtn.Text = "+"; UI.todoAddBtn.Parent = UI.pageTodo; addCorner(UI.todoAddBtn, 7)
	UI.todoScroll = Instance.new("ScrollingFrame"); UI.todoScroll.Size = UDim2.new(1, 0, 1, -42); UI.todoScroll.Position = UDim2.new(0, 0, 0, 42); UI.todoScroll.BackgroundTransparency = 1; UI.todoScroll.BorderSizePixel = 0; UI.todoScroll.ScrollBarThickness = 4; UI.todoScroll.ScrollBarImageColor3 = THEME.Border; UI.todoScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y; UI.todoScroll.CanvasSize = UDim2.new(0, 0, 0, 0); UI.todoScroll.Parent = UI.pageTodo
	local tdl = Instance.new("UIListLayout"); tdl.Padding = UDim.new(0, 6); tdl.SortOrder = Enum.SortOrder.LayoutOrder; tdl.Parent = UI.todoScroll
	UI.todoEmpty = Instance.new("TextLabel"); UI.todoEmpty.Size = UDim2.new(1, 0, 0, 44); UI.todoEmpty.BackgroundColor3 = THEME.Surface; UI.todoEmpty.Font = Enum.Font.Gotham; UI.todoEmpty.TextSize = 12; UI.todoEmpty.TextColor3 = THEME.TextMuted; UI.todoEmpty.Text = "Список задач пуст"; UI.todoEmpty.Parent = UI.todoScroll; addCorner(UI.todoEmpty, 8); addStroke(UI.todoEmpty, THEME.Border, 1)

	-- Вкладка 5: Архив
	local archBar = Instance.new("Frame"); archBar.Size = UDim2.new(1, 0, 0, 28); archBar.BackgroundColor3 = THEME.Surface; archBar.Parent = UI.pageArch; addCorner(archBar, 7); addStroke(archBar, THEME.Border, 1)
	local asp = Instance.new("UIPadding"); asp.PaddingTop = UDim.new(0, 2); asp.PaddingBottom = UDim.new(0, 2); asp.PaddingLeft = UDim.new(0, 2); asp.PaddingRight = UDim.new(0, 2); asp.Parent = archBar
	local subBk = Instance.new("TextButton"); subBk.Size = UDim2.new(0.5, 0, 1, 0); subBk.BackgroundColor3 = THEME.Accent; subBk.TextColor3 = Color3.new(1, 1, 1); subBk.Font = Enum.Font.GothamBold; subBk.TextSize = 11; subBk.Text = "Бэкапы"; subBk.AutoButtonColor = false; subBk.Parent = archBar; addCorner(subBk, 5)
	local subHi = Instance.new("TextButton"); subHi.Size = UDim2.new(0.5, 0, 1, 0); subHi.Position = UDim2.new(0.5, 0, 0, 0); subHi.BackgroundColor3 = THEME.Accent; subHi.BackgroundTransparency = 1; subHi.TextColor3 = THEME.TextMuted; subHi.Font = Enum.Font.GothamMedium; subHi.TextSize = 11; subHi.Text = "История"; subHi.AutoButtonColor = false; subHi.Parent = archBar; addCorner(subHi, 5)

	local bkPane = Instance.new("Frame"); bkPane.Size = UDim2.new(1, 0, 1, -36); bkPane.Position = UDim2.new(0, 0, 0, 36); bkPane.BackgroundTransparency = 1; bkPane.Parent = UI.pageArch
	UI.histScroll = Instance.new("ScrollingFrame"); UI.histScroll.Size = UDim2.new(1, 0, 1, -36); UI.histScroll.Position = UDim2.new(0, 0, 0, 36); UI.histScroll.BackgroundColor3 = Color3.fromRGB(21, 22, 29); UI.histScroll.BorderSizePixel = 0; UI.histScroll.Visible = false; UI.histScroll.ScrollBarThickness = 4; UI.histScroll.ScrollBarImageColor3 = THEME.Border; UI.histScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y; UI.histScroll.CanvasSize = UDim2.new(0, 0, 0, 0); UI.histScroll.Parent = UI.pageArch; addCorner(UI.histScroll, 8); addStroke(UI.histScroll, THEME.Border, 1)
	local hl = Instance.new("UIListLayout"); hl.Padding = UDim.new(0, 5); hl.SortOrder = Enum.SortOrder.LayoutOrder; hl.Parent = UI.histScroll
	local hp = Instance.new("UIPadding"); hp.PaddingTop = UDim.new(0, 8); hp.PaddingBottom = UDim.new(0, 8); hp.PaddingLeft = UDim.new(0, 8); hp.PaddingRight = UDim.new(0, 8); hp.Parent = UI.histScroll
	UI.histEmpty = Instance.new("TextLabel"); UI.histEmpty.Size = UDim2.new(1, 0, 0, 28); UI.histEmpty.BackgroundTransparency = 1; UI.histEmpty.Font = Enum.Font.Gotham; UI.histEmpty.TextSize = 12; UI.histEmpty.TextColor3 = THEME.TextMuted; UI.histEmpty.Text = "Изменений пока нет"; UI.histEmpty.Parent = UI.histScroll

	local function switchSub(sub)
		S.archiveSubTab = sub; bkPane.Visible = (sub == "backups"); UI.histScroll.Visible = (sub == "history")
		styleTab(subBk, sub == "backups"); styleTab(subHi, sub == "history")
		if sub == "backups" and S.connected and refreshBackupsUI then task.spawn(refreshBackupsUI) end
	end
	subBk.MouseButton1Click:Connect(function() switchSub("backups") end)
	subHi.MouseButton1Click:Connect(function() switchSub("history") end)

	local bkTop = Instance.new("Frame"); bkTop.Size = UDim2.new(1, 0, 0, 30); bkTop.BackgroundTransparency = 1; bkTop.Parent = bkPane
	UI.createBackupBtn = Instance.new("TextButton"); UI.createBackupBtn.Size = UDim2.new(1, -54, 1, 0); UI.createBackupBtn.BackgroundColor3 = THEME.Accent; UI.createBackupBtn.TextColor3 = Color3.new(1, 1, 1); UI.createBackupBtn.Font = Enum.Font.GothamBold; UI.createBackupBtn.TextSize = 12; UI.createBackupBtn.Text = "+ Создать бэкап"; UI.createBackupBtn.Parent = bkTop; addCorner(UI.createBackupBtn, 7)
	UI.reloadBackupsBtn = Instance.new("TextButton"); UI.reloadBackupsBtn.Size = UDim2.new(0, 46, 1, 0); UI.reloadBackupsBtn.Position = UDim2.new(1, -46, 0, 0); UI.reloadBackupsBtn.BackgroundColor3 = THEME.Surface; UI.reloadBackupsBtn.TextColor3 = THEME.Text; UI.reloadBackupsBtn.Font = Enum.Font.GothamBold; UI.reloadBackupsBtn.TextSize = 11; UI.reloadBackupsBtn.Text = "Обн."; UI.reloadBackupsBtn.Parent = bkTop; addCorner(UI.reloadBackupsBtn, 7); addStroke(UI.reloadBackupsBtn, THEME.Border, 1)
	UI.backupsScroll = Instance.new("ScrollingFrame"); UI.backupsScroll.Size = UDim2.new(1, 0, 1, -38); UI.backupsScroll.Position = UDim2.new(0, 0, 0, 38); UI.backupsScroll.BackgroundTransparency = 1; UI.backupsScroll.BorderSizePixel = 0; UI.backupsScroll.ScrollBarThickness = 4; UI.backupsScroll.ScrollBarImageColor3 = THEME.Border; UI.backupsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y; UI.backupsScroll.CanvasSize = UDim2.new(0, 0, 0, 0); UI.backupsScroll.Parent = bkPane
	local bkl = Instance.new("UIListLayout"); bkl.Padding = UDim.new(0, 7); bkl.SortOrder = Enum.SortOrder.LayoutOrder; bkl.Parent = UI.backupsScroll
	UI.backupsEmpty = Instance.new("TextLabel"); UI.backupsEmpty.Size = UDim2.new(1, 0, 0, 46); UI.backupsEmpty.BackgroundColor3 = THEME.Surface; UI.backupsEmpty.Font = Enum.Font.Gotham; UI.backupsEmpty.TextSize = 12; UI.backupsEmpty.TextColor3 = THEME.TextMuted; UI.backupsEmpty.Text = "Подключитесь, чтобы увидеть бэкапы"; UI.backupsEmpty.Parent = UI.backupsScroll; addCorner(UI.backupsEmpty, 8); addStroke(UI.backupsEmpty, THEME.Border, 1)

	switchTab("sync")
end
buildUI()

-- ===================== ХЕЛПЕРЫ И КОДЕК =====================
local function getRootKey(inst)
	local k = ROOT_KEY_MAP[inst]
	if k then return k end
	if TextChatService and inst.Parent == TextChatService and (inst.Name == "TextChannels" or inst.Name == "TextChatCommands") then
		ROOTS[inst.Name] = inst
		k = "ROOT:" .. inst.Name
		ROOT_KEY_MAP[inst] = k
		return k
	end
	return nil
end

local function isInAnyRoot(inst)
	if not inst or not inst.Parent or inst == Terrain or ROOT_KEY_MAP[inst] or isTempPluginObject(inst) or isProtectedSystemObject(inst) then
		return false
	end
	for _, root in ipairs(ROOT_LIST) do
		if inst:IsDescendantOf(root) then return true end
	end
	return false
end

local function resolveParent(parentId)
	if string.sub(parentId, 1, 5) == "ROOT:" then
		local key = string.sub(parentId, 6)
		local r = ROOTS[key]
		if r and r.Parent then return r end
		if TextChatService and (key == "TextChannels" or key == "TextChatCommands") then
			r = TextChatService:FindFirstChild(key)
			if r then ROOTS[key] = r; ROOT_KEY_MAP[r] = parentId end
			return r
		end
		return r
	end
	return S.idToInstance[parentId]
end

local function ensureSyncId(inst)
	local id = inst:GetAttribute("_SyncId")
	if id then
		local ex = S.idToInstance[id]
		if ex and ex ~= inst and isInAnyRoot(ex) then id = nil end
	end
	if not id then id = HttpService:GenerateGUID(false); inst:SetAttribute("_SyncId", id) end
	S.idToInstance[id] = inst
	return id
end

local function getDepth(inst)
	local d, cur = 0, inst
	while cur and cur.Parent and d < 64 do if ROOT_KEY_MAP[cur] then break end; d += 1; cur = cur.Parent end
	return d
end

local function getMyNick() local t = string.gsub(UI.nickBox.Text, "^%s*(.-)%s*$", "%1"); return t ~= "" and t or defaultNick end

local function getActiveScriptInfo()
	if not S.scriptLock then return "", "" end
	local ok, active = pcall(function() return StudioService.ActiveScript end)
	if ok and active and isInAnyRoot(active) then return ensureSyncId(active), active.Name end
	return "", ""
end

local function isInstanceGuarded(inst)
	if S.remoteApplyDepth > 0 then return true end
	local ts = S.remoteGuard[inst]
	if ts then if os.clock() < ts then return true end; S.remoteGuard[inst] = nil end
	return false
end

local function escapeRichText(str)
	return string.gsub(string.gsub(string.gsub(str or "", "&", "&amp;"), "<", "&lt;"), ">", "&gt;")
end

local function formatBackupDate(file, isoStr)
	local _, m, d, hh, mm, ss = string.match(file or "", "backup_(%d%d%d%d)%-(%d%d)%-(%d%d)_(%d%d)%-(%d%d)%-(%d%d)")
	if d and m and hh and mm then return string.format("%s.%s · %s:%s:%s", d, m, hh, mm, ss or "00") end
	local _, im, id, ih, imin = string.match(isoStr or "", "(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d)")
	return (id and im) and string.format("%s.%s · %s:%s", id, im, ih, imin) or (file or "Бэкап")
end

local function encodePropValue(val, pType)
	if val == nil then return nil end
	if pType == "p" then
		local t = type(val)
		if t == "number" then return isFinite(val) and val or nil end
		return (t == "string" or t == "boolean") and val or nil
	elseif pType == "c3" then return { val.R, val.G, val.B }
	elseif pType == "bc" then return val.Name
	elseif pType == "v2" then return { val.X, val.Y }
	elseif pType == "v3" then return { val.X, val.Y, val.Z }
	elseif pType == "cf" then return packCF(val)
	elseif pType == "u1" then return { val.Scale, val.Offset }
	elseif pType == "u2" then return { val.X.Scale, val.X.Offset, val.Y.Scale, val.Y.Offset }
	elseif pType == "rect" then return { val.Min.X, val.Min.Y, val.Max.X, val.Max.Y }
	elseif pType == "nr" then return { val.Min, val.Max }
	elseif pType == "ns" then
		local out = {}; for _, kp in ipairs(val.Keypoints) do table.insert(out, { kp.Time, kp.Value, kp.Envelope }) end; return out
	elseif pType == "cs" then
		local out = {}; for _, kp in ipairs(val.Keypoints) do table.insert(out, { kp.Time, kp.Value.R, kp.Value.G, kp.Value.B }) end; return out
	elseif pType == "ff" then
		if typeof(val) == "Font" and type(val.Family) == "string" and val.Family ~= "" then
			return { val.Family, val.Weight.Name, val.Style.Name }
		end
		return nil
	elseif pType == "en" then return val.Name ~= "Unknown" and val.Name or nil
	elseif pType == "ref" then return (typeof(val) == "Instance" and isInAnyRoot(val)) and ensureSyncId(val) or nil end
	return nil
end

local function decodePropValue(raw, pType, extra)
	if raw == nil then return nil end
	if pType == "p" then return raw
	elseif pType == "c3" then return Color3.new(raw[1], raw[2], raw[3])
	elseif pType == "bc" then return BrickColor.new(raw)
	elseif pType == "v2" then return Vector2.new(raw[1], raw[2])
	elseif pType == "v3" then return Vector3.new(raw[1], raw[2], raw[3])
	elseif pType == "cf" then return CFrame.new(table.unpack(raw))
	elseif pType == "u1" then return UDim.new(raw[1], raw[2])
	elseif pType == "u2" then return UDim2.new(raw[1], raw[2], raw[3], raw[4])
	elseif pType == "rect" then return Rect.new(raw[1], raw[2], raw[3], raw[4])
	elseif pType == "nr" then return NumberRange.new(raw[1], raw[2] or raw[1])
	elseif pType == "ns" then
		if type(raw) ~= "table" or #raw < 2 then return nil end
		local kps = {}; for _, kp in ipairs(raw) do table.insert(kps, NumberSequenceKeypoint.new(kp[1], kp[2], kp[3] or 0)) end
		local ok, s = pcall(NumberSequence.new, kps); return ok and s or nil
	elseif pType == "cs" then
		if type(raw) ~= "table" or #raw < 2 then return nil end
		local kps = {}; for _, kp in ipairs(raw) do table.insert(kps, ColorSequenceKeypoint.new(kp[1], Color3.new(kp[2], kp[3], kp[4]))) end
		local ok, s = pcall(ColorSequence.new, kps); return ok and s or nil
	elseif pType == "ff" then
		if type(raw) ~= "table" or type(raw[1]) ~= "string" or raw[1] == "" then return nil end
		local w = (raw[2] and Enum.FontWeight[raw[2]]) or Enum.FontWeight.Regular
		local st = (raw[3] and Enum.FontStyle[raw[3]]) or Enum.FontStyle.Normal
		local ok, f = pcall(Font.new, raw[1], w, st)
		return ok and f or nil
	elseif pType == "en" then
		local ok, enumTbl = pcall(function() return Enum[extra] end)
		return (ok and enumTbl) and enumTbl[raw] or nil
	end
	return nil
end

local function serializeService(svc, syncId, className, spec)
	local props = {}
	for _, p in ipairs(spec) do
		local ok, val = pcall(function() return svc[p[1]] end)
		if ok and val ~= nil then local enc = encodePropValue(val, p[2]); if enc ~= nil then props[p[1]] = enc end end
	end
	return { type = "upsert", id = syncId, className = className, name = svc.Name, props = props }
end

local function applyService(svc, ev, spec, enabledFlag)
	if not enabledFlag or type(ev.props) ~= "table" then return end
	S.serviceGuardUntil = os.clock() + 0.35
	for _, p in ipairs(spec) do
		local dec = decodePropValue(ev.props[p[1]], p[2], p[3])
		if dec ~= nil then pcall(function() if svc[p[1]] ~= dec then svc[p[1]] = dec end end) end
	end
end

-- ===================== TERRAIN (БЫСТРАЯ РАСПАКОВКА + АДАПТИВНЫЙ БЮДЖЕТ) =====================
local function getTerrainBoundsSig()
	local e = Terrain.MaxExtents
	return string.format("%d,%d,%d:%d,%d,%d", e.Min.X, e.Min.Y, e.Min.Z, e.Max.X, e.Max.Y, e.Max.Z)
end

local function chunkRegion3(cx, cy, cz)
	local x0, y0, z0, span = cx * TERRAIN_CHUNK * 4, cy * TERRAIN_CHUNK * 4, cz * TERRAIN_CHUNK * 4, TERRAIN_CHUNK * 4
	return Region3.new(Vector3.new(x0, y0, z0), Vector3.new(x0 + span, y0 + span, z0 + span))
end

local function readTerrainChunkRLE(cx, cy, cz)
	local ok, mats, occs = pcall(function() return Terrain:ReadVoxels(chunkRegion3(cx, cy, cz), 4) end)
	if not ok or not mats or not occs then return nil, nil end
	local sz = mats.Size
	local sx, sy, sZ = sz.X, sz.Y, sz.Z
	local rle, curCode, curCnt, airMat = {}, -1, 0, Enum.Material.Air

	for x = 1, sx do
		local mx, ox = mats[x], occs[x]
		for y = 1, sy do
			local mxy, oxy = mx[y], ox[y]
			for z = 1, sZ do
				local m, o = mxy[z], oxy[z]
				local code = (m ~= airMat and o > 0.002) and (m.Value * 256 + math.clamp(math.floor(o * 255 + 0.5), 1, 255)) or 0
				if code == curCode then curCnt += 1
				else
					if curCnt > 0 then table.insert(rle, curCode); table.insert(rle, curCnt) end
					curCode, curCnt = code, 1
				end
			end
		end
	end
	if curCnt > 0 then table.insert(rle, curCode); table.insert(rle, curCnt) end
	if #rle == 2 and rle[1] == 0 then return nil, nil end
	return rle, table.concat(rle, ",")
end

local function applyTerrainChunkEvent(ev)
	if not S.syncTerrain or type(ev.rle) ~= "table" then return end
	local cx, cy, cz = ev.cx, ev.cy, ev.cz
	if cx == nil or cy == nil or cz == nil then return end
	local sx, sy, sZ, airMat = TERRAIN_CHUNK, TERRAIN_CHUNK, TERRAIN_CHUNK, Enum.Material.Air
	local mats, occs = table.create(sx), table.create(sx)
	for x = 1, sx do
		local mx, ox = table.create(sy), table.create(sy)
		for y = 1, sy do mx[y] = table.create(sZ, airMat); ox[y] = table.create(sZ, 0) end
		mats[x], occs[x] = mx, ox
	end

	local rle, idx, syz = ev.rle, 0, sy * sZ
	for i = 1, #rle, 2 do
		local code, cnt = rle[i], rle[i + 1] or 0
		if code == 0 then
			idx += cnt
		else
			local q = code % 256
			local mat, occ = MAT_BY_VAL[(code - q) / 256] or Enum.Material.Grass, q / 255
			local x = math.floor(idx / syz) + 1
			local rem = idx % syz
			local y = math.floor(rem / sZ) + 1
			local z = (rem % sZ) + 1
			idx += cnt
			for _ = 1, cnt do
				if x <= sx then mats[x][y][z] = mat; occs[x][y][z] = occ end
				z += 1
				if z > sZ then
					z = 1; y += 1
					if y > sy then y = 1; x += 1 end
				end
			end
		end
	end

	pcall(function() Terrain:WriteVoxels(chunkRegion3(cx, cy, cz), 4, mats, occs) end)
	S.terrainChunkHashes[string.format("%d,%d,%d", cx, cy, cz)] = table.concat(rle, ",")
	S.lastTerrainBounds = getTerrainBoundsSig()
end

local function clearTerrainChunkById(id)
	if not S.syncTerrain then return end
	local cx, cy, cz = string.match(id, "^TERRAIN:(-?%d+),(-?%d+),(-?%d+)$")
	if cx and cy and cz then
		local nx, ny, nz = tonumber(cx), tonumber(cy), tonumber(cz)
		pcall(function() Terrain:FillRegion(chunkRegion3(nx, ny, nz), 4, Enum.Material.Air) end)
		S.terrainChunkHashes[string.format("%d,%d,%d", nx, ny, nz)] = nil
		S.lastTerrainBounds = getTerrainBoundsSig()
	end
end

local function collectTerrainDelta(isFull)
	local eventsOut = {}
	if not S.syncTerrain then return eventsOut end
	local ext = Terrain.MaxExtents
	S.lastTerrainBounds = getTerrainBoundsSig()

	local seenKeys, tSlice, budget = {}, os.clock(), isFull and 0.014 or 0.005
	if ext.Min.X < ext.Max.X and ext.Min.Y < ext.Max.Y and ext.Min.Z < ext.Max.Z then
		local minCx, maxCx = math.floor(ext.Min.X / TERRAIN_CHUNK), math.floor((ext.Max.X - 1) / TERRAIN_CHUNK)
		local minCy, maxCy = math.floor(ext.Min.Y / TERRAIN_CHUNK), math.floor((ext.Max.Y - 1) / TERRAIN_CHUNK)
		local minCz, maxCz = math.floor(ext.Min.Z / TERRAIN_CHUNK), math.floor((ext.Max.Z - 1) / TERRAIN_CHUNK)
		if (maxCx - minCx + 1) * (maxCy - minCy + 1) * (maxCz - minCz + 1) > TERRAIN_MAX_CHUNKS then
			minCx, maxCx = math.max(minCx, -12), math.min(maxCx, 12)
			minCy, maxCy = math.max(minCy, -4), math.min(maxCy, 8)
			minCz, maxCz = math.max(minCz, -12), math.min(maxCz, 12)
		end

		for cx = minCx, maxCx do
			for cy = minCy, maxCy do
				for cz = minCz, maxCz do
					local key = string.format("%d,%d,%d", cx, cy, cz)
					local rle, hash = readTerrainChunkRLE(cx, cy, cz)
					if rle and hash then
						seenKeys[key] = true
						if isFull or S.terrainChunkHashes[key] ~= hash then
							S.terrainChunkHashes[key] = hash
							table.insert(eventsOut, { type = "upsert", id = "TERRAIN:" .. key, className = "TerrainChunk", name = "Terrain", cx = cx, cy = cy, cz = cz, rle = rle })
						end
					elseif not isFull and S.terrainChunkHashes[key] ~= nil then
						S.terrainChunkHashes[key] = nil
						table.insert(eventsOut, { type = "delete", id = "TERRAIN:" .. key })
					end
					if os.clock() - tSlice > budget then task.wait(); tSlice = os.clock() end
				end
			end
		end
	end

	for key in pairs(S.terrainChunkHashes) do
		if not seenKeys[key] then
			S.terrainChunkHashes[key] = nil
			if not isFull then table.insert(eventsOut, { type = "delete", id = "TERRAIN:" .. key }) end
		end
	end
	return eventsOut
end

-- ===================== СЕРИАЛИЗАЦИЯ И ПРИМЕНЕНИЕ ОБЪЕКТОВ =====================
local function serializeInstance(inst)
	if not ALLOWED_CLASSES[inst.ClassName] or not inst.Parent then return nil end
	local parent = inst.Parent
	local parentId = getRootKey(parent) or (ALLOWED_CLASSES[parent.ClassName] and ensureSyncId(parent) or parent:GetAttribute("_SyncId"))
	if not parentId then return nil end

	local syncId = ensureSyncId(inst)
	local data = { type = "upsert", id = syncId, className = inst.ClassName, name = inst.Name, parentId = parentId, props = {} }

	local attrs = nil
	for k, v in pairs(inst:GetAttributes()) do
		if k ~= "_SyncId" then
			local t = typeof(v)
			if t == "string" or t == "number" or t == "boolean" then
				if not attrs then attrs = {} end
				attrs[k] = v
			end
		end
	end
	if attrs then data.attributes = attrs end

	local okT, tags = pcall(function() return CollectionService:GetTags(inst) end)
	if okT and type(tags) == "table" and #tags > 0 then
		data.tags = tags
		S.lastTagsCache[inst] = table.concat(tags, "\0")
	else
		S.lastTagsCache[inst] = ""
	end

	if inst:IsA("LuaSourceContainer") then
		local lock = S.remoteLocks[syncId]
		if S.scriptLock and lock and lock.clientId ~= S.clientId then
			setLockBanner("Скрипт «" .. inst.Name .. "» занят (" .. tostring(lock.name) .. ")", true)
			return nil
		end
		data.source = inst.Source
	end

	local tpl = getDefaultTemplate(inst.ClassName)
	local isMeshPart = (inst.ClassName == "MeshPart")

	for _, spec in ipairs(getSpecsForInstance(inst)) do
		for _, p in ipairs(spec.props) do
			local pn, pt, readOnly = p[1], p[2], p[4]
			local ok, val = pcall(function() return inst[pn] end)
			if ok and val ~= nil then
				local skipDefault = false
				if tpl and not readOnly and pt ~= "ref" and pn ~= "CFrame" and pn ~= "WorldPivot"
					and not (isMeshPart and (pn == "Size" or pn == "TextureID")) then
					local okDef, defVal = pcall(function() return tpl[pn] end)
					if okDef and defVal ~= nil and valuesEqual(val, defVal) then
						skipDefault = true
					end
				end
				if not skipDefault then
					local enc = encodePropValue(val, pt)
					if enc ~= nil then data.props[pn] = enc end
				end
			end
		end
	end
	return data
end

local function unwatchInstance(inst)
	local conns = S.instanceConns[inst]
	if conns then for _, c in ipairs(conns) do c:Disconnect() end; S.instanceConns[inst] = nil end
	S.remoteGuard[inst] = nil; S.lastTagsCache[inst] = nil
end

local function watchInstance(inst)
	if S.instanceConns[inst] or not ALLOWED_CLASSES[inst.ClassName] then return end
	ensureArchivable(inst)
	ensureSyncId(inst)
	local c1 = inst.Changed:Connect(function(prop)
		if prop == "Archivable" then
			ensureArchivable(inst)
			return
		end
		if S.connected and not isInstanceGuarded(inst) and SYNC_PROPS[prop] then S.pendingUpserts[inst] = true end
	end)
	local c2 = inst.AttributeChanged:Connect(function(attr) if S.connected and attr ~= "_SyncId" and not isInstanceGuarded(inst) then S.pendingUpserts[inst] = true end end)
	S.instanceConns[inst] = { c1, c2 }
end

local function updateScriptSourceSafe(inst, newSource)
	if inst.Source == newSource then return end
	S.remoteGuard[inst] = os.clock() + 0.5
	if ScriptEditorService then
		if pcall(function() ScriptEditorService:UpdateSourceAsync(inst, function() return newSource end) end) then return end
	end
	pcall(function() inst.Source = newSource end)
end

local function getMeshSpec(props)
	local meshId = props and props.MeshId or ""
	local colName = (props and props.CollisionFidelity) or "Default"
	local renName = (props and props.RenderFidelity) or "Automatic"
	local colEnum = Enum.CollisionFidelity[colName] or Enum.CollisionFidelity.Default
	local renEnum = Enum.RenderFidelity[renName] or Enum.RenderFidelity.Automatic
	return meshId, colEnum, renEnum, meshId .. "|" .. colName .. "|" .. renName
end

local function createInstanceForEvent(ev)
	if ev.className == "MeshPart" and ev.props and ev.props.MeshId and ev.props.MeshId ~= "" then
		local meshId, colEnum, renEnum, cacheKey = getMeshSpec(ev.props)
		local cached = S.meshCache[cacheKey]
		if cached == false then
			return Instance.new("Part")
		elseif cached then
			local okClone, cloned = pcall(function() return cached:Clone() end)
			if okClone and cloned then return cloned end
		end
		local ok, mesh = pcall(function()
			return InsertService:CreateMeshPartAsync(meshId, colEnum, renEnum)
		end)
		if ok and mesh then
			pcall(function() mesh.Archivable = true end)
			local okTpl, tpl = pcall(function() return mesh:Clone() end)
			if okTpl and tpl then S.meshCache[cacheKey] = tpl end
			return mesh
		end
		S.meshCache[cacheKey] = false
		return Instance.new("Part")
	end
	local ok, created = pcall(Instance.new, ev.className)
	return ok and created or nil
end

-- Параллельный прогрев уникальных MeshPart перед загрузкой снимка
local function prewarmMeshesAsync(items)
	if type(items) ~= "table" then return end
	local toLoad, seen = {}, {}
	for _, ev in ipairs(items) do
		if ev.type == "upsert" and ev.className == "MeshPart" and type(ev.props) == "table" then
			local meshId, colEnum, renEnum, cacheKey = getMeshSpec(ev.props)
			if meshId ~= "" and S.meshCache[cacheKey] == nil and not seen[cacheKey] then
				seen[cacheKey] = true
				table.insert(toLoad, { id = meshId, col = colEnum, ren = renEnum, key = cacheKey })
			end
		end
	end
	if #toLoad == 0 then return end

	local total, done, nextIdx = #toLoad, 0, 1
	local workers = math.min(6, total)
	local finished = 0
	for _ = 1, workers do
		task.spawn(function()
			while S.connected do
				local idx = nextIdx
				if idx > total then break end
				nextIdx += 1
				local job = toLoad[idx]
				if S.meshCache[job.key] == nil then
					local ok, mesh = pcall(function()
						return InsertService:CreateMeshPartAsync(job.id, job.col, job.ren)
					end)
					if ok and mesh then
						pcall(function() mesh.Archivable = true end)
						S.meshCache[job.key] = mesh
					else
						S.meshCache[job.key] = false
					end
				end
				done += 1
				setStatus(string.format("Загрузка мешей: %d / %d", done, total), THEME.Warning)
			end
			finished += 1
		end)
	end
	while finished < workers do task.wait(0.02) end
end

local function applyEvent(ev, isSnapshot)
	if ev.type == "delete" then
		if string.sub(ev.id or "", 1, 8) == "TERRAIN:" then clearTerrainChunkById(ev.id); return true end
		local target = S.idToInstance[ev.id]
		if target then S.idToInstance[ev.id] = nil; unwatchInstance(target); pcall(function() target:Destroy() end) end
		return true
	end
	if ev.type ~= "upsert" then return true end
	if ev.className == "TerrainChunk" then applyTerrainChunkEvent(ev); return true end
	if ev.id == TERRAIN_SVC_ID or ev.className == "TerrainService" then applyService(Terrain, ev, TERRAIN_SVC_SPEC, S.syncTerrain); return true end
	if ev.id == LIGHTING_ID or ev.className == "LightingService" then applyService(Lighting, ev, LIGHTING_SPEC, S.syncServices); return true end
	if ev.id == STARTER_PLAYER_ID or ev.className == "StarterPlayerService" then applyService(StarterPlayer, ev, STARTER_PLAYER_SPEC, S.syncServices); return true end
	if ev.id == WORKSPACE_SVC_ID or ev.className == "WorkspaceService" then applyService(workspace, ev, WORKSPACE_SVC_SPEC, S.syncServices); return true end

	local parent = resolveParent(ev.parentId)
	if not parent then return false end

	local inst = S.idToInstance[ev.id]
	local isNew = false
	if not inst or not inst.Parent then
		inst = createInstanceForEvent(ev); if not inst then return true end
		isNew = true
		S.remoteGuard[inst] = os.clock() + 0.5
		ensureArchivable(inst)
		inst:SetAttribute("_SyncId", ev.id)
		S.idToInstance[ev.id] = inst
		watchInstance(inst)
	else
		S.remoteGuard[inst] = os.clock() + 0.5
		ensureArchivable(inst)
	end

	if inst.Name ~= ev.name then inst.Name = ev.name end
	if inst.Parent ~= parent then inst.Parent = parent end

	local evAttrs = (type(ev.attributes) == "table") and ev.attributes or nil
	if evAttrs then
		for k, v in pairs(evAttrs) do
			if k ~= "_SyncId" and inst:GetAttribute(k) ~= v then pcall(function() inst:SetAttribute(k, v) end) end
		end
	end
	for k in pairs(inst:GetAttributes()) do
		if k ~= "_SyncId" and (not evAttrs or evAttrs[k] == nil) then pcall(function() inst:SetAttribute(k, nil) end) end
	end

	local evTags = (type(ev.tags) == "table" and #ev.tags > 0) and ev.tags or nil
	local wantedTags = nil
	if evTags then
		wantedTags = {}
		for _, tag in ipairs(evTags) do
			wantedTags[tag] = true
			if not CollectionService:HasTag(inst, tag) then pcall(function() CollectionService:AddTag(inst, tag) end) end
		end
	end
	local okC, curTags = pcall(function() return CollectionService:GetTags(inst) end)
	if okC and type(curTags) == "table" and #curTags > 0 then
		for _, tag in ipairs(curTags) do
			if not wantedTags or not wantedTags[tag] then pcall(function() CollectionService:RemoveTag(inst, tag) end) end
		end
	end
	S.lastTagsCache[inst] = evTags and table.concat(evTags, "\0") or ""

	if inst:IsA("LuaSourceContainer") and ev.source ~= nil then
		local myLock = S.remoteLocks[ev.id] and S.remoteLocks[ev.id].clientId == S.clientId
		if isSnapshot or not myLock then updateScriptSourceSafe(inst, ev.source) end
	end

	local propsTbl = (type(ev.props) == "table") and ev.props or {}
	local tpl = (not isNew) and getDefaultTemplate(inst.ClassName) or nil
	local isMeshPart = (inst.ClassName == "MeshPart")

	for _, spec in ipairs(getSpecsForInstance(inst)) do
		if spec.disableWhileLinking then pcall(function() inst.Enabled = false end) end
		for _, p in ipairs(spec.props) do
			local pn, pt, ex, readOnly = p[1], p[2], p[3], p[4]
			if not readOnly then
				if pt == "ref" then
					table.insert(S.pendingLinks, { inst = inst, prop = pn, targetId = propsTbl[pn], refClass = ex })
				elseif spec.disableWhileLinking and pn == "Enabled" then
					table.insert(S.pendingLinks, { inst = inst, prop = "Enabled", val = (propsTbl.Enabled ~= false) })
				else
					local rawVal = propsTbl[pn]
					if rawVal ~= nil then
						local dec = decodePropValue(rawVal, pt, ex)
						if dec ~= nil then
							pcall(function() if inst[pn] ~= dec then inst[pn] = dec end end)
						end
					elseif tpl and pn ~= "CFrame" and pn ~= "WorldPivot"
						and not (pn == "Font" and propsTbl.FontFace ~= nil)
						and not (isMeshPart and (pn == "Size" or pn == "TextureID")) then
						local okDef, defVal = pcall(function() return tpl[pn] end)
						if okDef and defVal ~= nil then
							pcall(function() if inst[pn] ~= defVal then inst[pn] = defVal end end)
						end
					end
				end
			end
		end
	end
	return true
end

local function flushPendingLinks()
	if #S.pendingLinks == 0 then return end
	for _, l in ipairs(S.pendingLinks) do
		if l.inst and l.inst.Parent and l.refClass then
			S.remoteGuard[l.inst] = os.clock() + 0.4
			local t = l.targetId and S.idToInstance[l.targetId] or nil
			pcall(function() l.inst[l.prop] = (t and t:IsA(l.refClass)) and t or nil end)
		end
	end
	for _, l in ipairs(S.pendingLinks) do
		if l.inst and l.inst.Parent and l.val ~= nil then
			S.remoteGuard[l.inst] = os.clock() + 0.4; pcall(function() l.inst[l.prop] = l.val end)
		end
	end
	table.clear(S.pendingLinks)
end

local function applyBatchOrdered(items, isSnapshot)
	table.clear(S.pendingLinks)
	S.remoteApplyDepth += 1
	local recId = (not isSnapshot) and beginHistoryRecording("Sync") or nil
	local budget = isSnapshot and 0.014 or 0.005
	pcall(function()
		local rem, tSlice = items, os.clock()
		for _ = 1, 20 do
			local nxt, prog = {}, false
			for _, ev in ipairs(rem) do
				if applyEvent(ev, isSnapshot) then
					prog = true
					if os.clock() - tSlice > budget then task.wait(); tSlice = os.clock() end
				else table.insert(nxt, ev) end
			end
			if #nxt == 0 or not prog then break end; rem = nxt
		end
		flushPendingLinks()
	end)
	if not isSnapshot then finishHistoryRecording(recId, "Sync", true) end
	S.remoteApplyDepth -= 1
end

-- ===================== СЕТЬ И ТОЧНЫЙ ПОДСЧЁТ РАЗМЕРА ЧАНКА =====================
httpRequest = function(method, path, bodyTable)
	local t0 = os.clock()
	local req = { Url = S.serverUrl .. path, Method = method, Headers = { ["Content-Type"] = "application/json" } }
	if bodyTable then req.Body = HttpService:JSONEncode(bodyTable) end
	local ok, res = pcall(function() return HttpService:RequestAsync(req) end)
	local ms = math.floor((os.clock() - t0) * 1000)
	if not ok then return nil, tostring(res), ms, 0 end
	local dOk, dec = pcall(function() return HttpService:JSONDecode(res.Body) end)
	if not res.Success then return nil, (dOk and dec and dec.error) or ("HTTP " .. tostring(res.StatusCode)), ms, res.StatusCode end
	return dOk and dec or nil, dOk and nil or "Ошибка JSON", ms, res.StatusCode
end

local function estimatePropBytes(v)
	local t = type(v)
	if t == "string" then return #v + 6
	elseif t == "number" then return 12
	elseif t == "boolean" then return 6
	elseif t == "table" then
		local sum = 4
		for _, item in ipairs(v) do
			local it = type(item)
			if it == "table" then sum += #item * 12 + 4
			elseif it == "string" then sum += #item + 6
			else sum += 12 end
		end
		return sum
	end
	return 14
end

local function estimateEventBytes(ev)
	if ev.rle then return #ev.rle * 7 + 140 end
	local bytes = 150 + #(ev.name or "")
	if ev.source then bytes += #ev.source + 20 end
	if ev.props then
		for k, v in pairs(ev.props) do bytes += #k + 4 + estimatePropBytes(v) end
	end
	if ev.attributes then
		for k, v in pairs(ev.attributes) do bytes += #k + 4 + estimatePropBytes(v) end
	end
	if ev.tags then
		for _, tag in ipairs(ev.tags) do bytes += #tag + 4 end
	end
	return bytes
end

local function splitByBudget(items)
	local chunks, cur, curBytes = {}, {}, 0
	for _, ev in ipairs(items) do
		local sz = estimateEventBytes(ev)
		if #cur > 0 and (#cur >= MAX_CHUNK_ITEMS or curBytes + sz > MAX_CHUNK_BYTES) then
			table.insert(chunks, cur); cur, curBytes = {}, 0
		end
		table.insert(cur, ev); curBytes += sz
	end
	if #cur > 0 then table.insert(chunks, cur) end
	return chunks
end

-- ===================== 3D-ГОЛОВЫ И ЧИСТАЯ СЛЕЖКА =====================
local function ensureVisualsFolder()
	local cam = workspace.CurrentCamera
	if not cam then return nil end
	if not S.visualsFolder or S.visualsFolder.Parent ~= cam then
		local ex = cam:FindFirstChild("_MiniTC_Visuals"); if ex then ex:Destroy() end
		S.visualsFolder = Instance.new("Folder"); S.visualsFolder.Name = "_MiniTC_Visuals"; S.visualsFolder.Archivable = false; S.visualsFolder.Parent = cam
		for _, v in pairs(S.peerVisuals) do v.destroyed = true end
		table.clear(S.peerVisuals)
	end
	return S.visualsFolder
end

local function setPeerVisualHidden(v, hidden)
	if not v or v.hidden == hidden then return end
	v.hidden = hidden
	if hidden then
		if v.headModel then v.headModel.Parent = nil end
		if v.orb then v.orb.Parent = nil end
	else
		local folder = ensureVisualsFolder()
		if folder then
			if v.headModel then v.headModel.Parent = folder
			elseif v.orb then v.orb.Parent = folder end
		end
	end
end

local function destroyPeerVisual(pid)
	local v = S.peerVisuals[pid]; if not v then return end
	v.destroyed = true
	if v.orb then pcall(function() v.orb:Destroy() end) end
	if v.headModel then pcall(function() v.headModel:Destroy() end) end
	for _, b in pairs(v.boxes) do pcall(function() b:Destroy() end) end
	S.peerVisuals[pid] = nil
end

local function stripVisualPart(part)
	for _, d in ipairs(part:GetDescendants()) do
		if d:IsA("BaseScript") or d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Sound") or d:IsA("TouchTransmitter") or d:IsA("Animator") then d:Destroy() end
	end
	part.Anchored = true; part.CanCollide = false; part.CanQuery = false; part.CanTouch = false; part.CastShadow = false; part.Locked = true; part.Archivable = false
end

local function loadPeerHeadAsync(pid, v, userId, peerName)
	v.headRequested = true
	task.spawn(function()
		local uid = tonumber(userId) or 0
		if uid == 0 and peerName and peerName ~= "" then
			if S.avatarIdCache[peerName] ~= nil then uid = S.avatarIdCache[peerName]
			else
				local ok, r = pcall(function() return Players:GetUserIdFromNameAsync(peerName) end)
				uid = (ok and type(r) == "number" and r > 0) and r or 0; S.avatarIdCache[peerName] = uid
			end
		end
		if uid <= 0 then return end
		local ok, charModel = pcall(function() return Players:CreateHumanoidModelFromUserId(uid) end)
		if not ok or not charModel then return end
		local origHead = charModel:FindFirstChild("Head")
		if not origHead or not origHead:IsA("BasePart") then charModel:Destroy(); return end

		local hm = Instance.new("Model"); hm.Name = "Head_" .. tostring(peerName); hm.Archivable = false
		local hc = origHead:Clone(); stripVisualPart(hc); hc.CFrame = CFrame.new(0, 0, 0); hc.Parent = hm
		local atts = {}
		for _, ch in ipairs(origHead:GetChildren()) do if ch:IsA("Attachment") then atts[ch.Name] = ch.CFrame end end
		for _, ch in ipairs(charModel:GetChildren()) do
			if ch:IsA("Accessory") then
				local h = ch:FindFirstChild("Handle")
				if h and h:IsA("BasePart") then
					for _, a in ipairs(h:GetChildren()) do
						if a:IsA("Attachment") and HEAD_ATTACHMENTS[a.Name] and atts[a.Name] then
							local ap = h:Clone(); stripVisualPart(ap); ap.CFrame = hc.CFrame * atts[a.Name] * a.CFrame:Inverse(); ap.Parent = hm; break
						end
					end
				end
			end
		end
		hm.PrimaryPart = hc; hm.WorldPivot = hc.CFrame; charModel:Destroy()

		if v.destroyed or not S.connected or not S.showCursors or S.peerVisuals[pid] ~= v then hm:Destroy(); return end
		local folder = ensureVisualsFolder(); if not folder then hm:Destroy(); return end
		local startCF = v.currentCF or v.targetCFrame or CFrame.new(0, 10, 0)
		hm:PivotTo(startCF)
		hm.Parent = (S.spectatingPeerId == pid) and nil or folder
		if v.tag and v.tag.Parent then v.tag.StudsOffset = Vector3.new(0, 1.75, 0); v.tag.Adornee = hc; v.tag.Parent = hc end
		if v.orb then pcall(function() v.orb:Destroy() end); v.orb = nil end
		v.headModel = hm; v.currentCF = startCF; v.hidden = (S.spectatingPeerId == pid)
	end)
end

setSpectatingPeer = function(targetPid)
	local prevPid = S.spectatingPeerId
	if prevPid == targetPid then return end
	if prevPid and S.peerVisuals[prevPid] then setPeerVisualHidden(S.peerVisuals[prevPid], false) end
	S.spectatingPeerId = targetPid; S.lastTeamFp = ""

	if targetPid then
		local peer = S.latestPeersById[targetPid]
		UI.specLabel.Text = "Слежка: " .. tostring(peer and peer.name or "Игрок")
		if S.peerVisuals[targetPid] then setPeerVisualHidden(S.peerVisuals[targetPid], true) end
		local v = S.peerVisuals[targetPid]
		local cf = (v and v.targetCFrame) or (peer and peer._cf)
		local cam = workspace.CurrentCamera
		if cf and cam then cam.CFrame = cf; cam.Focus = cf * CFrame.new(0, 0, -20) end
	end
	refreshPagesTopOffset()
end

local function updatePeerVisuals(peersList)
	local folder = ensureVisualsFolder(); if not folder then return end
	if not S.showCursors then for pid in pairs(S.peerVisuals) do destroyPeerVisual(pid) end; return end

	local activeIds = {}
	for _, peer in ipairs(peersList) do
		local pid = peer.clientId; activeIds[pid] = true
		local isSpec = (S.spectatingPeerId == pid)
		local col = Color3.new((peer.color and peer.color[1]) or 0.23, (peer.color and peer.color[2]) or 0.51, (peer.color and peer.color[3]) or 0.96)
		local v = S.peerVisuals[pid]
		local missingVisual = not v or (not v.hidden and not v.headModel and (not v.orb or not v.orb.Parent)) or (not v.hidden and v.headModel and not v.headModel.Parent)
		if missingVisual then
			if v then destroyPeerVisual(pid) end
			local orb = Instance.new("Part"); orb.Name = "Cam_" .. peer.name; orb.Shape = Enum.PartType.Ball; orb.Size = Vector3.new(0.95, 0.95, 0.95); orb.Material = Enum.Material.Neon; orb.Color = col; stripVisualPart(orb)
			orb.Parent = isSpec and nil or folder
			local tag = Instance.new("BillboardGui"); tag.Size = UDim2.new(0, 148, 0, 24); tag.StudsOffset = Vector3.new(0, 1.4, 0); tag.AlwaysOnTop = true; tag.Adornee = orb; tag.Parent = orb
			local lbl = Instance.new("TextLabel"); lbl.Size = UDim2.fromScale(1, 1); lbl.BackgroundColor3 = THEME.Bg; lbl.BackgroundTransparency = 0.2; lbl.Font = Enum.Font.GothamBold; lbl.TextSize = 11; lbl.Parent = tag; addCorner(lbl, 6); local st = addStroke(lbl, col, 1.2)
			v = { orb = orb, headModel = nil, tag = tag, label = lbl, tagStroke = st, currentCF = nil, targetCFrame = nil, boxes = {}, headRequested = false, destroyed = false, hidden = isSpec }
			S.peerVisuals[pid] = v
		end

		setPeerVisualHidden(v, isSpec)
		if v.orb then v.orb.Color = col end; if v.tagStroke then v.tagStroke.Color = col end; v.label.TextColor3 = col
		v.label.Text = peer.inTest and (peer.name .. " · Play") or ((peer.activeScriptName and peer.activeScriptName ~= "") and (peer.name .. " · " .. peer.activeScriptName) or peer.name)

		if peer._cf then
			if not v.currentCF then
				v.currentCF = peer._cf
				if not v.hidden then
					if v.headModel then v.headModel:PivotTo(peer._cf) elseif v.orb then v.orb.CFrame = peer._cf end
				end
			end
			v.targetCFrame = peer._cf
		end
		if not v.headRequested then loadPeerHeadAsync(pid, v, peer.userId, peer.name) end

		local wanted = {}
		if peer.selectedIds then
			for _, sid in ipairs(peer.selectedIds) do
				local t = S.idToInstance[sid]
				if t and t:IsDescendantOf(workspace) and (t:IsA("BasePart") or t:IsA("Model")) then wanted[sid] = t end
			end
		end
		for sid, box in pairs(v.boxes) do
			if not wanted[sid] or not box.Parent then pcall(function() box:Destroy() end); v.boxes[sid] = nil
			else box.Color3 = col; box.SurfaceColor3 = col end
		end
		for sid, target in pairs(wanted) do
			if not v.boxes[sid] then
				local box = Instance.new("SelectionBox"); box.Color3 = col; box.SurfaceColor3 = col; box.SurfaceTransparency = 0.88; box.LineThickness = 0.05; box.Adornee = target; box.Archivable = false; box.Parent = folder
				v.boxes[sid] = box
			end
		end
	end
	for pid in pairs(S.peerVisuals) do if not activeIds[pid] then destroyPeerVisual(pid) end end
end

-- ===================== UI СПИСКИ =====================
renderTodosList = function(todos)
	for _, ch in ipairs(UI.todoScroll:GetChildren()) do if ch:IsA("Frame") then ch:Destroy() end end
	if not todos or #todos == 0 then UI.todoEmpty.Visible = true; return end
	UI.todoEmpty.Visible = false
	for idx, t in ipairs(todos) do
		local row = Instance.new("Frame"); row.Size = UDim2.new(1, 0, 0, 38); row.BackgroundColor3 = THEME.Surface; row.LayoutOrder = idx; row.Parent = UI.todoScroll; addCorner(row, 7); addStroke(row, t.done and Color3.fromRGB(36, 72, 52) or THEME.Border, 1)
		local chk = Instance.new("TextButton"); chk.Size = UDim2.new(0, 22, 0, 22); chk.Position = UDim2.new(0, 8, 0.5, -11); chk.BackgroundColor3 = t.done and THEME.Success or THEME.Input; chk.TextColor3 = Color3.new(1, 1, 1); chk.Font = Enum.Font.GothamBold; chk.TextSize = 12; chk.Text = t.done and "V" or ""; chk.Parent = row; addCorner(chk, 5); addStroke(chk, t.done and THEME.Success or THEME.Border, 1)
		local lbl = Instance.new("TextLabel"); lbl.Size = UDim2.new(1, -68, 1, 0); lbl.Position = UDim2.new(0, 38, 0, 0); lbl.BackgroundTransparency = 1; lbl.Font = Enum.Font.Gotham; lbl.TextSize = 12; lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.TextTruncate = Enum.TextTruncate.AtEnd; lbl.TextColor3 = t.done and THEME.TextMuted or THEME.Text; lbl.Text = t.text; lbl.Parent = row
		local del = Instance.new("TextButton"); del.Size = UDim2.new(0, 24, 0, 24); del.Position = UDim2.new(1, -30, 0.5, -12); del.BackgroundColor3 = THEME.SurfaceHover; del.TextColor3 = THEME.TextMuted; del.Font = Enum.Font.GothamBold; del.TextSize = 11; del.Text = "X"; del.Parent = row; addCorner(del, 5)
		local tid = t.id
		chk.MouseButton1Click:Connect(function() if S.connected then task.spawn(function() local r = httpRequest("POST", "/todos/toggle", { id = tid }); if r and r.todos then S.lastTodosSeq = r.todosSeq or S.lastTodosSeq; renderTodosList(r.todos) end end) end end)
		del.MouseButton1Click:Connect(function() if S.connected then task.spawn(function() local r = httpRequest("POST", "/todos/delete", { id = tid }); if r and r.todos then S.lastTodosSeq = r.todosSeq or S.lastTodosSeq; renderTodosList(r.todos) end end) end end)
	end
end

renderHistoryList = function(hist)
	for _, ch in ipairs(UI.histScroll:GetChildren()) do if ch:IsA("TextLabel") and ch ~= UI.histEmpty then ch:Destroy() end end
	if not hist or #hist == 0 then UI.histEmpty.Visible = true; return end
	UI.histEmpty.Visible = false
	for idx, h in ipairs(hist) do
		local lbl = Instance.new("TextLabel"); lbl.Size = UDim2.new(1, 0, 0, 0); lbl.AutomaticSize = Enum.AutomaticSize.Y; lbl.BackgroundTransparency = 1; lbl.Font = Enum.Font.Gotham; lbl.TextSize = 11; lbl.TextWrapped = true; lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.RichText = true; lbl.LayoutOrder = idx
		lbl.Text = string.format('<font color="#64748B">%s</font>  <font color="#93C5FD"><b>%s</b></font> <font color="#CBD5E1">%s</font> <font color="#F8FAFC">%s</font>', h.time or "--:--", escapeRichText(h.actor), escapeRichText(h.action), escapeRichText(h.target))
		lbl.Parent = UI.histScroll
	end
end

local function renderBackupsList(backups)
	for _, ch in ipairs(UI.backupsScroll:GetChildren()) do if ch:IsA("Frame") then ch:Destroy() end end
	if not backups or #backups == 0 then UI.backupsEmpty.Visible = true; UI.backupsEmpty.Text = S.connected and "Бэкапов пока нет" or "Подключитесь, чтобы увидеть бэкапы"; return end
	UI.backupsEmpty.Visible = false
	local tagMap = { auto = { label = "Авто", color = THEME.TextMuted }, manual = { label = "Ручной", color = THEME.Accent }, ["pre-restore"] = { label = "До отката", color = THEME.Warning } }
	for idx, b in ipairs(backups) do
		local card = Instance.new("Frame"); card.Size = UDim2.new(1, 0, 0, 50); card.BackgroundColor3 = THEME.Surface; card.LayoutOrder = idx; card.Parent = UI.backupsScroll; addCorner(card, 8); addStroke(card, THEME.Border, 1)
		local tLbl = Instance.new("TextLabel"); tLbl.Size = UDim2.new(1, -124, 0, 17); tLbl.Position = UDim2.new(0, 10, 0, 7); tLbl.BackgroundTransparency = 1; tLbl.Font = Enum.Font.GothamBold; tLbl.TextSize = 12; tLbl.TextColor3 = THEME.Text; tLbl.TextXAlignment = Enum.TextXAlignment.Left; tLbl.TextTruncate = Enum.TextTruncate.AtEnd; tLbl.Text = formatBackupDate(b.file, b.savedAt); tLbl.Parent = card
		local ti = tagMap[b.tag] or tagMap.auto
		local sLbl = Instance.new("TextLabel"); sLbl.Size = UDim2.new(1, -124, 0, 15); sLbl.Position = UDim2.new(0, 10, 0, 26); sLbl.BackgroundTransparency = 1; sLbl.Font = Enum.Font.Gotham; sLbl.TextSize = 11; sLbl.TextColor3 = ti.color; sLbl.TextXAlignment = Enum.TextXAlignment.Left; sLbl.TextTruncate = Enum.TextTruncate.AtEnd; sLbl.Text = string.format("%s · %d об. · %d КБ", ti.label, b.itemCount or 0, b.sizeKb or 1); sLbl.Parent = card
		local rBtn = Instance.new("TextButton"); rBtn.Size = UDim2.new(0, 72, 0, 26); rBtn.Position = UDim2.new(1, -114, 0.5, -13); rBtn.BackgroundColor3 = THEME.SurfaceHover; rBtn.TextColor3 = THEME.Text; rBtn.Font = Enum.Font.GothamBold; rBtn.TextSize = 11; rBtn.Text = "Откатить"; rBtn.Parent = card; addCorner(rBtn, 6); local rSt = addStroke(rBtn, THEME.Border, 1)
		local dBtn = Instance.new("TextButton"); dBtn.Size = UDim2.new(0, 28, 0, 26); dBtn.Position = UDim2.new(1, -36, 0.5, -13); dBtn.BackgroundColor3 = THEME.SurfaceHover; dBtn.TextColor3 = THEME.TextMuted; dBtn.Font = Enum.Font.GothamBold; dBtn.TextSize = 12; dBtn.Text = "X"; dBtn.Parent = card; addCorner(dBtn, 6); local dSt = addStroke(dBtn, THEME.Border, 1)

		local fKey, rA, dA = b.file, false, false
		rBtn.MouseButton1Click:Connect(function()
			if not S.connected or S.isBusy then return end
			if not rA then
				rA = true; rBtn.Text = "Точно?"; rBtn.BackgroundColor3 = THEME.Warning; rBtn.TextColor3 = Color3.fromRGB(20, 20, 24); rSt.Color = THEME.Warning
				task.delay(4, function() if rA and rBtn and rBtn.Parent then rA = false; rBtn.Text = "Откатить"; rBtn.BackgroundColor3 = THEME.SurfaceHover; rBtn.TextColor3 = THEME.Text; rSt.Color = THEME.Border end end)
				return
			end
			rA = false; S.isBusy = true; rBtn.Text = "..."
			task.spawn(function()
				setStatus("Откат бэкапа...", THEME.Warning)
				local res, err = httpRequest("POST", "/backups/restore", { file = fKey, clientId = S.clientId, name = getMyNick() })
				if not res then setStatus(tostring(err), THEME.Danger); S.isBusy = false; if rBtn and rBtn.Parent then rBtn.Text = "Откатить"; rBtn.BackgroundColor3 = THEME.SurfaceHover; rBtn.TextColor3 = THEME.Text; rSt.Color = THEME.Border end; return end
				S.serverEpoch = res.epoch or S.serverEpoch; S.lastSeq = 0
				if res.backups then renderBackupsList(res.backups) end
				pullSnapshot(true); S.isBusy = false
			end)
		end)
		dBtn.MouseButton1Click:Connect(function()
			if not S.connected or S.isBusy then return end
			if not dA then
				dA = true; dBtn.Text = "?"; dBtn.BackgroundColor3 = THEME.Danger; dBtn.TextColor3 = Color3.new(1, 1, 1); dSt.Color = THEME.Danger
				task.delay(4, function() if dA and dBtn and dBtn.Parent then dA = false; dBtn.Text = "X"; dBtn.BackgroundColor3 = THEME.SurfaceHover; dBtn.TextColor3 = THEME.TextMuted; dSt.Color = THEME.Border end end)
				return
			end
			dA = false; dBtn.Text = "..."
			task.spawn(function()
				local res, err = httpRequest("POST", "/backups/delete", { file = fKey, clientId = S.clientId })
				if res and res.backups then renderBackupsList(res.backups); setStatus("Бэкап удалён", THEME.Success) else setStatus(tostring(err), THEME.Danger) end
			end)
		end)
	end
end

refreshBackupsUI = function()
	if not S.connected then renderBackupsList(nil); return end
	local res = httpRequest("GET", "/backups")
	if res and res.backups then renderBackupsList(res.backups) end
end

local function clearChatUI()
	for _, ch in ipairs(UI.chatScroll:GetChildren()) do if (ch:IsA("Frame") or ch:IsA("TextLabel")) and ch ~= UI.chatEmpty then ch:Destroy() end end
	S.chatMsgCount = 0; UI.chatEmpty.Visible = true
end

local function appendChatMessage(msg)
	UI.chatEmpty.Visible = false; S.chatMsgCount += 1
	if msg.isSystem then
		local r = Instance.new("Frame"); r.Size = UDim2.new(1, 0, 0, 22); r.BackgroundTransparency = 1; r.LayoutOrder = S.chatMsgCount; r.Parent = UI.chatScroll
		local p = Instance.new("TextLabel"); p.Size = UDim2.new(1, -12, 1, 0); p.Position = UDim2.new(0, 6, 0, 0); p.BackgroundColor3 = THEME.Surface; p.Font = Enum.Font.GothamMedium; p.TextSize = 10; p.TextColor3 = THEME.TextMuted; p.TextTruncate = Enum.TextTruncate.AtEnd; p.Text = (msg.time or "--:--") .. " · " .. tostring(msg.text or ""); p.Parent = r; addCorner(p, 11)
	else
		local isMine = (msg.clientId == S.clientId) or (S.userId > 0 and msg.userId == S.userId)
		local col = Color3.new((msg.color and msg.color[1]) or 0.23, (msg.color and msg.color[2]) or 0.51, (msg.color and msg.color[3]) or 0.96)
		local row = Instance.new("Frame"); row.Size = UDim2.new(1, 0, 0, 0); row.AutomaticSize = Enum.AutomaticSize.Y; row.BackgroundTransparency = 1; row.LayoutOrder = S.chatMsgCount; row.Parent = UI.chatScroll
		local ava = createAvatarWidget(row, 30, msg.userId, msg.name, col); ava.Position = isMine and UDim2.new(1, -30, 0, 2) or UDim2.new(0, 0, 0, 2)
		local bbl = Instance.new("Frame"); bbl.Size = UDim2.new(0.90, -36, 0, 0); bbl.Position = isMine and UDim2.new(0.10, 0, 0, 0) or UDim2.new(0, 36, 0, 0); bbl.AutomaticSize = Enum.AutomaticSize.Y; bbl.BackgroundColor3 = isMine and THEME.BubbleMine or THEME.Surface; bbl.BorderSizePixel = 0; bbl.Parent = row; addCorner(bbl, 10); addStroke(bbl, isMine and THEME.BubbleMineStroke or THEME.Border, 1)
		local bp = Instance.new("UIPadding"); bp.PaddingTop = UDim.new(0, 6); bp.PaddingBottom = UDim.new(0, 7); bp.PaddingLeft = UDim.new(0, 10); bp.PaddingRight = UDim.new(0, 10); bp.Parent = bbl
		local bl = Instance.new("UIListLayout"); bl.Padding = UDim.new(0, 2); bl.SortOrder = Enum.SortOrder.LayoutOrder; bl.Parent = bbl
		local meta = Instance.new("TextLabel"); meta.Size = UDim2.new(1, 0, 0, 14); meta.BackgroundTransparency = 1; meta.Font = Enum.Font.GothamBold; meta.TextSize = 11; meta.TextXAlignment = Enum.TextXAlignment.Left; meta.RichText = true; meta.LayoutOrder = 1
		meta.Text = string.format('<font color="rgb(%d,%d,%d)">%s</font>  <font color="#7B879E">%s</font>', math.floor(col.R * 255), math.floor(col.G * 255), math.floor(col.B * 255), escapeRichText(msg.name), msg.time or "--:--"); meta.Parent = bbl
		local body = Instance.new("TextLabel"); body.Size = UDim2.new(1, 0, 0, 0); body.AutomaticSize = Enum.AutomaticSize.Y; body.BackgroundTransparency = 1; body.Font = Enum.Font.Gotham; body.TextSize = 12; body.TextColor3 = THEME.Text; body.TextWrapped = true; body.TextXAlignment = Enum.TextXAlignment.Left; body.LayoutOrder = 2; body.Text = tostring(msg.text or ""); body.Parent = bbl
	end
	if S.chatMsgCount > 100 then for _, ch in ipairs(UI.chatScroll:GetChildren()) do if ch:IsA("Frame") and ch.LayoutOrder <= S.chatMsgCount - 100 then ch:Destroy() end end end
	task.defer(function() UI.chatScroll.CanvasPosition = Vector2.new(0, 999999) end)
end

local function updateTeamTab(peersList)
	table.clear(S.latestPeersById)
	local sig = {}
	for _, p in ipairs(peersList) do
		if p.cameraCFrame then p._cf = CFrame.new(table.unpack(p.cameraCFrame)) end
		S.latestPeersById[p.clientId] = p
		table.insert(sig, string.format("%s|%d|%s|%s|%s|%s", p.clientId, p.userId or 0, p.name, p.activeScriptName or "", tostring(p.inTest), tostring(S.spectatingPeerId == p.clientId)))
	end
	if S.spectatingPeerId and not S.latestPeersById[S.spectatingPeerId] then setSpectatingPeer(nil) end
	table.sort(sig); local fp = table.concat(sig, ";")
	UI.tabTeam.Text = "Люди·" .. tostring(#peersList + 1)
	if fp == S.lastTeamFp then return end
	S.lastTeamFp = fp

	for _, ch in ipairs(UI.teamScroll:GetChildren()) do if ch:IsA("Frame") then ch:Destroy() end end
	UI.teamEmpty.Visible = (#peersList == 0)
	for _, peer in ipairs(peersList) do
		local col = Color3.new((peer.color and peer.color[1]) or 0.23, (peer.color and peer.color[2]) or 0.51, (peer.color and peer.color[3]) or 0.96)
		local isSpec = (S.spectatingPeerId == peer.clientId)
		local card = Instance.new("Frame"); card.Size = UDim2.new(1, 0, 0, 52); card.BackgroundColor3 = THEME.Surface; card.Parent = UI.teamScroll; addCorner(card, 8); addStroke(card, isSpec and THEME.Accent or (peer.inTest and THEME.Success or THEME.Border), 1)
		local ava = createAvatarWidget(card, 32, peer.userId, peer.name, col); ava.Position = UDim2.new(0, 10, 0.5, -16)
		local nLbl = Instance.new("TextLabel"); nLbl.Size = UDim2.new(1, -142, 0, 18); nLbl.Position = UDim2.new(0, 50, 0, 8); nLbl.BackgroundTransparency = 1; nLbl.TextColor3 = THEME.Text; nLbl.Font = Enum.Font.GothamBold; nLbl.TextSize = 12; nLbl.TextXAlignment = Enum.TextXAlignment.Left; nLbl.TextTruncate = Enum.TextTruncate.AtEnd; nLbl.Text = peer.name; nLbl.Parent = card
		local hasScr = peer.activeScriptName and peer.activeScriptName ~= ""
		local sLbl = Instance.new("TextLabel"); sLbl.Size = UDim2.new(1, -142, 0, 16); sLbl.Position = UDim2.new(0, 50, 0, 26); sLbl.BackgroundTransparency = 1; sLbl.Font = Enum.Font.Gotham; sLbl.TextSize = 11; sLbl.TextXAlignment = Enum.TextXAlignment.Left; sLbl.TextTruncate = Enum.TextTruncate.AtEnd
		sLbl.TextColor3 = peer.inTest and THEME.Success or (hasScr and THEME.Warning or THEME.TextMuted)
		sLbl.Text = peer.inTest and "В Team Test (Play)" or (hasScr and ("Скрипт: " .. peer.activeScriptName) or "В 3D-сцене"); sLbl.Parent = card
		local tpBtn = Instance.new("TextButton"); tpBtn.Size = UDim2.new(0, 36, 0, 26); tpBtn.Position = UDim2.new(1, -86, 0.5, -13); tpBtn.BackgroundColor3 = THEME.SurfaceHover; tpBtn.TextColor3 = THEME.Text; tpBtn.Font = Enum.Font.GothamBold; tpBtn.TextSize = 11; tpBtn.Text = "ТП"; tpBtn.Parent = card; addCorner(tpBtn, 6); addStroke(tpBtn, THEME.Border, 1)
		local spBtn = Instance.new("TextButton"); spBtn.Size = UDim2.new(0, 38, 0, 26); spBtn.Position = UDim2.new(1, -44, 0.5, -13); spBtn.BackgroundColor3 = isSpec and THEME.Accent or THEME.SurfaceHover; spBtn.TextColor3 = isSpec and Color3.new(1, 1, 1) or THEME.Text; spBtn.Font = Enum.Font.GothamBold; spBtn.TextSize = 11; spBtn.Text = isSpec and "Стоп" or "Сл."; spBtn.Parent = card; addCorner(spBtn, 6); addStroke(spBtn, isSpec and THEME.Accent or THEME.Border, 1)
		local pid = peer.clientId
		tpBtn.MouseButton1Click:Connect(function()
			setSpectatingPeer(nil)
			local fr = S.latestPeersById[pid]; local cam = workspace.CurrentCamera
			if fr and fr._cf and cam then
				local cf = fr._cf * CFrame.new(0, 0, 4)
				cam.CFrame = cf; cam.Focus = fr._cf * CFrame.new(0, 0, -15)
			end
		end)
		spBtn.MouseButton1Click:Connect(function()
			setSpectatingPeer((S.spectatingPeerId == pid) and nil or pid)
			updateTeamTab(peersList)
		end)
	end
end

-- ===================== СИНХРОНИЗАЦИЯ И ПЕРЕНОС КАРТЫ =====================
pullSnapshot = function(alreadyLocked, preloadedSnap)
	if not alreadyLocked then if S.isBusy then return end; S.isBusy = true end
	setStatus("Загрузка карты...", THEME.Warning)
	local snap, err, ms = preloadedSnap, nil, nil
	if not snap then snap, err, ms = httpRequest("GET", "/snapshot") end
	if not snap then setStatus("Ошибка: " .. tostring(err), THEME.Danger); if not alreadyLocked then S.isBusy = false end; return end

	S.serverEpoch = snap.epoch or S.serverEpoch; S.lastSeq = snap.lastSeq or S.lastSeq
	if ms then UI.pingBadge.Text = tostring(ms) .. " ms" end
	table.clear(S.failedBatch); table.clear(S.pendingUpserts); table.clear(S.pendingDeletes)
	S.pendingLighting = false; S.pendingStarterPlayer = false; S.pendingTerrainSvc = false; S.pendingWorkspace = false; S.terrainScanAt = 0

	if snap.items and #snap.items > 0 then
		prewarmMeshesAsync(snap.items)
	end

	local validIds = {}
	if snap.items then for _, it in ipairs(snap.items) do if it.id then validIds[it.id] = true end end end

	S.remoteApplyDepth += 1
	local recId = beginHistoryRecording("Snapshot")
	pcall(function()
		local toDestroy, survivors = {}, {}
		for _, root in ipairs(ROOT_LIST) do
			for _, d in ipairs(root:GetDescendants()) do
				if ALLOWED_CLASSES[d.ClassName] and isInAnyRoot(d) then
					if d:IsA("WeldConstraint") or d:IsA("Motor6D") or d:IsA("Weld") then pcall(function() d.Enabled = false end) end
					local sid = d:GetAttribute("_SyncId")
					if not sid or not validIds[sid] then table.insert(toDestroy, d) else survivors[sid] = d end
				end
			end
		end
		local tSlice = os.clock()
		for _, inst in ipairs(toDestroy) do
			unwatchInstance(inst)
			if inst and inst.Parent then pcall(function() inst:Destroy() end) end
			if os.clock() - tSlice > 0.014 then task.wait(); tSlice = os.clock() end
		end
		table.clear(S.idToInstance)
		for sid, inst in pairs(survivors) do if inst and isInAnyRoot(inst) then S.idToInstance[sid] = inst; watchInstance(inst) end end

		if S.syncTerrain then pcall(function() Terrain:Clear() end); table.clear(S.terrainChunkHashes) end
		if snap.items and #snap.items > 0 then applyBatchOrdered(snap.items, true) end
		sweepSceneArchivable(0.014)
		S.lastTerrainBounds = getTerrainBoundsSig()
	end)
	finishHistoryRecording(recId, "Snapshot", true)

	task.wait(0.08)
	table.clear(S.pendingUpserts); table.clear(S.pendingDeletes); table.clear(S.failedBatch)
	S.pendingLighting = false; S.pendingStarterPlayer = false; S.pendingTerrainSvc = false; S.pendingWorkspace = false; S.terrainScanAt = 0
	S.serviceGuardUntil = os.clock() + 0.35; S.remoteApplyDepth -= 1
	setStatus(snap.items and #snap.items > 0 and ("Онлайн · " .. tostring(#snap.items) .. " об.") or "Онлайн · пусто", THEME.Success)
	if not alreadyLocked then S.isBusy = false end
end

local function clearRootListenersOnly()
	for _, c in ipairs(S.rootConnections) do c:Disconnect() end
	table.clear(S.rootConnections)
end

local function clearAllWatchers()
	clearRootListenersOnly()
	for inst in pairs(S.instanceConns) do unwatchInstance(inst) end
	table.clear(S.idToInstance)
end

disconnectAll = function()
	if S.connected then pcall(function() httpRequest("POST", "/disconnect", { clientId = S.clientId }) end) end
	S.connected = false; S.isConnecting = false; S.awaitingConflict = false; S.pendingConnect = nil
	S.isBusy = false; S.spectatingPeerId = nil; S.consecutiveErrors = 0
	S.pendingLighting = false; S.pendingStarterPlayer = false; S.pendingTerrainSvc = false; S.pendingWorkspace = false; S.terrainScanAt = 0
	S.teamTestActive = false; S.testCount = 0; S.lastCamHash = ""
	UI.conflictCard.Visible = false
	saveSetting("MiniTC_Connected", false); refreshTeamTestCard(); refreshPagesTopOffset()
	if S.renderBound then pcall(function() RunService:UnbindFromRenderStep(RENDER_BIND_NAME) end); S.renderBound = false end
	clearAllWatchers()
	table.clear(S.pendingUpserts); table.clear(S.pendingDeletes); table.clear(S.pendingLinks); table.clear(S.failedBatch)
	table.clear(S.remoteLocks); table.clear(S.latestPeersById); table.clear(S.terrainChunkHashes)
	for _, v in pairs(S.peerVisuals) do v.destroyed = true end
	table.clear(S.peerVisuals); S.lastTeamFp = ""
	renderBackupsList(nil); renderTodosList(nil); renderHistoryList(nil)
	if S.visualsFolder then S.visualsFolder:Destroy(); S.visualsFolder = nil end
	UI.connectBtn.Text = "Подключиться"; UI.connectBtn.BackgroundColor3 = THEME.Accent
	setStatus("Отключено", THEME.TextMuted); UI.pingBadge.Text = PLUGIN_VERSION; setLockBanner("", false); UI.tabTeam.Text = "Люди"
end

local function scheduleTerrainScanIfRelevant(actionName)
	if not S.connected or not S.syncTerrain or S.remoteApplyDepth > 0 or S.isBusy then return end
	local nameStr = tostring(actionName or "")
	if string.sub(nameStr, 1, 7) == "MiniTC_" then return end
	local low = string.lower(nameStr)
	for _, kw in ipairs(TERRAIN_KEYWORDS) do
		if string.find(low, kw, 1, true) then S.terrainScanAt = os.clock() + 0.35; return end
	end
end

local function bindRoots(skipExistingScan)
	if skipExistingScan then clearRootListenersOnly() else clearAllWatchers() end
	table.insert(S.rootConnections, Lighting.Changed:Connect(function(p)
		if S.connected and S.syncServices and S.remoteApplyDepth == 0 and os.clock() >= S.serviceGuardUntil and LIGHTING_WATCH[p] then S.pendingLighting = true end
	end))
	table.insert(S.rootConnections, StarterPlayer.Changed:Connect(function(p)
		if S.connected and S.syncServices and S.remoteApplyDepth == 0 and os.clock() >= S.serviceGuardUntil and STARTER_PLAYER_WATCH[p] then S.pendingStarterPlayer = true end
	end))
	table.insert(S.rootConnections, workspace.Changed:Connect(function(p)
		if S.connected and S.syncServices and S.remoteApplyDepth == 0 and os.clock() >= S.serviceGuardUntil and WORKSPACE_SVC_WATCH[p] then S.pendingWorkspace = true end
	end))
	table.insert(S.rootConnections, Terrain.Changed:Connect(function(p)
		if S.connected and S.syncTerrain and S.remoteApplyDepth == 0 and os.clock() >= S.serviceGuardUntil and TERRAIN_SVC_WATCH[p] then S.pendingTerrainSvc = true end
	end))

	pcall(function() table.insert(S.rootConnections, ChangeHistoryService.OnRecordingFinished:Connect(scheduleTerrainScanIfRelevant)) end)
	pcall(function()
		table.insert(S.rootConnections, ChangeHistoryService.OnUndo:Connect(scheduleTerrainScanIfRelevant))
		table.insert(S.rootConnections, ChangeHistoryService.OnRedo:Connect(scheduleTerrainScanIfRelevant))
	end)

	S.lastTerrainBounds = getTerrainBoundsSig()

	for _, root in ipairs(ROOT_LIST) do
		if not skipExistingScan then
			for _, d in ipairs(root:GetDescendants()) do
				if ALLOWED_CLASSES[d.ClassName] and isInAnyRoot(d) then watchInstance(d) end
			end
		end
		table.insert(S.rootConnections, root.DescendantAdded:Connect(function(d)
			if not isTempPluginObject(d) then ensureArchivable(d) end
			if not S.connected or isInstanceGuarded(d) then return end
			if ALLOWED_CLASSES[d.ClassName] and isInAnyRoot(d) then
				watchInstance(d); local sid = d:GetAttribute("_SyncId"); if sid then S.pendingDeletes[sid] = nil end
				S.pendingUpserts[d] = true
			end
		end))
		table.insert(S.rootConnections, root.DescendantRemoving:Connect(function(d)
			if not S.connected or isInstanceGuarded(d) then return end
			task.defer(function()
				if not S.connected or S.remoteApplyDepth > 0 or S.isBusy then return end
				if isInAnyRoot(d) then S.pendingUpserts[d] = true; return end
				local id = d:GetAttribute("_SyncId")
				if id and S.idToInstance[id] == d then
					S.idToInstance[id] = nil; unwatchInstance(d); S.pendingUpserts[d] = nil; S.pendingDeletes[id] = d
				end
			end)
		end))
	end
end

local function pushBatchChunked(batch)
	local chunks, blockedFirst = splitByBudget(batch), nil
	for idx, chunk in ipairs(chunks) do
		local res, err = httpRequest("POST", "/push", { clientId = S.clientId, name = getMyNick(), epoch = S.serverEpoch, events = chunk })
		if not res then
			local unsent = {}
			for c = idx, #chunks do
				for _, ev in ipairs(chunks[c]) do if #unsent < MAX_RETRY_BATCH then table.insert(unsent, ev) end end
			end
			return false, err, nil, unsent
		end
		if res.needSnapshot then return false, "NEED_SNAPSHOT", nil, nil end
		if res.blocked and #res.blocked > 0 and not blockedFirst then blockedFirst = res.blocked[1] end
		if idx < #chunks then task.wait(0.01) end
	end
	return true, nil, blockedFirst, nil
end

flushPendingChanges = function()
	for _, s in ipairs(Selection:Get()) do
		if ALLOWED_CLASSES[s.ClassName] and isInAnyRoot(s) and not isInstanceGuarded(s) then
			local ok, tags = pcall(function() return CollectionService:GetTags(s) end)
			if ok and type(tags) == "table" then
				local h = (#tags > 0) and table.concat(tags, "\0") or ""
				if S.lastTagsCache[s] ~= nil and S.lastTagsCache[s] ~= h then S.pendingUpserts[s] = true end
				S.lastTagsCache[s] = h
			end
		end
	end

	if S.syncTerrain and S.remoteApplyDepth == 0 then
		if getTerrainBoundsSig() ~= S.lastTerrainBounds then
			S.terrainScanAt = math.min(S.terrainScanAt > 0 and S.terrainScanAt or math.huge, os.clock() + 0.35)
		end
	end

	local uCnt = 0; for _ in pairs(S.pendingUpserts) do uCnt += 1 end
	if uCnt > 80 then task.wait(0.05) end

	local batch = {}
	if #S.failedBatch > 0 then for _, ev in ipairs(S.failedBatch) do table.insert(batch, ev) end; table.clear(S.failedBatch) end
	if S.pendingLighting then S.pendingLighting = false; if S.syncServices then table.insert(batch, serializeService(Lighting, LIGHTING_ID, "LightingService", LIGHTING_SPEC)) end end
	if S.pendingStarterPlayer then S.pendingStarterPlayer = false; if S.syncServices then table.insert(batch, serializeService(StarterPlayer, STARTER_PLAYER_ID, "StarterPlayerService", STARTER_PLAYER_SPEC)) end end
	if S.pendingWorkspace then S.pendingWorkspace = false; if S.syncServices then table.insert(batch, serializeService(workspace, WORKSPACE_SVC_ID, "WorkspaceService", WORKSPACE_SVC_SPEC)) end end
	if S.pendingTerrainSvc then S.pendingTerrainSvc = false; if S.syncTerrain then table.insert(batch, serializeService(Terrain, TERRAIN_SVC_ID, "TerrainService", TERRAIN_SVC_SPEC)) end end

	if S.syncTerrain and S.terrainScanAt > 0 and os.clock() >= S.terrainScanAt then
		S.terrainScanAt = 0
		for _, tev in ipairs(collectTerrainDelta(false)) do table.insert(batch, tev) end
	end

	local upList = {}; for inst in pairs(S.pendingUpserts) do if isInAnyRoot(inst) then table.insert(upList, inst) end end; table.clear(S.pendingUpserts)
	if #upList > 1 then table.sort(upList, function(a, b) return getDepth(a) < getDepth(b) end) end
	for _, inst in ipairs(upList) do local s = serializeInstance(inst); if s then table.insert(batch, s) end end

	if next(S.pendingDeletes) ~= nil then
		local ds = {}
		for id, inst in pairs(S.pendingDeletes) do local al = S.idToInstance[id]; if not (al and isInAnyRoot(al)) then ds[id] = inst end end
		table.clear(S.pendingDeletes)
		for id, inst in pairs(ds) do
			local anc, p = false, inst.Parent
			while p do local pid = p:GetAttribute("_SyncId"); if pid and ds[pid] then anc = true; break end; p = p.Parent end
			if not anc then table.insert(batch, { type = "delete", id = id }) end
		end
	end
	if #batch == 0 then return false, false end

	local okP, errP, blk, unsent = pushBatchChunked(batch)
	if not okP then
		if errP == "NEED_SNAPSHOT" then return true, true end
		if unsent then S.failedBatch = unsent end
		setStatus("Переподключение...", THEME.Warning)
	elseif blk then setLockBanner("Заблокировано: «" .. tostring(blk.name) .. "» занят " .. tostring(blk.owner), true) end
	return true, false
end

uploadFullScene = function(alreadyLocked)
	if not alreadyLocked then if not S.connected or S.isBusy then return end; S.isBusy = true end
	S.pendingLighting = false; S.pendingStarterPlayer = false; S.pendingTerrainSvc = false; S.pendingWorkspace = false; S.terrainScanAt = 0
	table.clear(S.remoteLocks); table.clear(S.pendingUpserts); table.clear(S.pendingDeletes); table.clear(S.failedBatch)
	setStatus("Сбор объектов...", THEME.Warning)

	local allItems, skipped, tSlice = {}, {}, os.clock()
	if S.syncServices then
		table.insert(allItems, serializeService(Lighting, LIGHTING_ID, "LightingService", LIGHTING_SPEC))
		table.insert(allItems, serializeService(StarterPlayer, STARTER_PLAYER_ID, "StarterPlayerService", STARTER_PLAYER_SPEC))
		table.insert(allItems, serializeService(workspace, WORKSPACE_SVC_ID, "WorkspaceService", WORKSPACE_SVC_SPEC))
	end
	if S.syncTerrain then table.insert(allItems, serializeService(Terrain, TERRAIN_SVC_ID, "TerrainService", TERRAIN_SVC_SPEC)) end

	local function collect(parent)
		for _, ch in ipairs(parent:GetChildren()) do
			if isTempPluginObject(ch) then
				continue
			elseif isProtectedSystemObject(ch) or getRootKey(ch) then
				collect(ch)
			elseif ALLOWED_CLASSES[ch.ClassName] and isInAnyRoot(ch) then
				watchInstance(ch)
				local ev = serializeInstance(ch)
				if ev then table.insert(allItems, ev) end
				if os.clock() - tSlice > 0.014 then task.wait(); tSlice = os.clock() end
				collect(ch)
			else
				skipped[ch.ClassName] = (skipped[ch.ClassName] or 0) + 1
			end
		end
	end
	for _, root in ipairs(ROOT_LIST) do collect(root) end

	local skipReport = {}
	for cls, cnt in pairs(skipped) do
		table.insert(skipReport, string.format("%s (%d)", cls, cnt))
	end
	if #skipReport > 0 then
		table.sort(skipReport)
		warn("[" .. PLUGIN_NAME .. "] Пропущены неподдерживаемые классы: " .. table.concat(skipReport, ", "))
	end

	if S.syncTerrain then
		setStatus("Сбор Terrain...", THEME.Warning)
		for _, tev in ipairs(collectTerrainDelta(true)) do table.insert(allItems, tev) end
	end

	local stRes, stErr = httpRequest("POST", "/upload/start", { clientId = S.clientId, name = getMyNick() })
	if not stRes or not stRes.uploadId then setStatus(tostring(stErr), THEME.Danger); if not alreadyLocked then S.isBusy = false end; return end

	-- Параллельная отправка чанков в 6 потоков с передачей chunkIndex
	local chunks = splitByBudget(allItems)
	local total, sent, nextIdx, uploadErr = #allItems, 0, 1, nil
	if #chunks > 0 then
		local workers = math.min(6, #chunks)
		local finished = 0
		for _ = 1, workers do
			task.spawn(function()
				while not uploadErr and S.connected do
					local idx = nextIdx
					if idx > #chunks then break end
					nextIdx += 1
					local chunk = chunks[idx]
					local cRes, cErr = httpRequest("POST", "/upload/chunk", {
						uploadId = stRes.uploadId,
						chunkIndex = idx - 1,
						items = chunk,
					})
					if not cRes then uploadErr = cErr or "Ошибка сети"; break end
					sent += #chunk
					setStatus(string.format("Отправка: %d / %d", sent, total), THEME.Warning)
				end
				finished += 1
			end)
		end
		while finished < workers do task.wait(0.02) end
	end

	if uploadErr or not S.connected then
		if uploadErr then setStatus("Ошибка: " .. tostring(uploadErr), THEME.Danger) end
		if not alreadyLocked then S.isBusy = false end
		return
	end

	local comRes, comErr = httpRequest("POST", "/upload/commit", { uploadId = stRes.uploadId, clientId = S.clientId })
	if not comRes then setStatus("Ошибка: " .. tostring(comErr), THEME.Danger); if not alreadyLocked then S.isBusy = false end; return end
	S.serverEpoch = comRes.epoch or S.serverEpoch; S.lastSeq = comRes.lastSeq or 0
	setStatus("Карта отправлена · " .. tostring(total) .. " об.", THEME.Success)
	if not alreadyLocked then S.isBusy = false end
	refreshBackupsUI()
end

local function startSyncLoop()
	if S.renderBound then pcall(function() RunService:UnbindFromRenderStep(RENDER_BIND_NAME) end) end
	S.renderBound = true
	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 10, function(dt)
		local dtSafe = math.min(dt, 0.1)
		local alpha = 1 - math.exp(-15 * dtSafe)

		if S.showCursors then
			for _, v in pairs(S.peerVisuals) do
				if not v.hidden and v.targetCFrame and v.currentCF then
					local d = (v.currentCF.Position - v.targetCFrame.Position).Magnitude
					if d > 0.004 or v.currentCF.LookVector:Dot(v.targetCFrame.LookVector) < 0.9999 then
						v.currentCF = (d > 60) and v.targetCFrame or v.currentCF:Lerp(v.targetCFrame, alpha)
						if v.headModel and v.headModel.Parent then v.headModel:PivotTo(v.currentCF)
						elseif v.orb and v.orb.Parent then v.orb.CFrame = v.currentCF end
					end
				end
			end
		end

		if S.spectatingPeerId then
			local v = S.peerVisuals[S.spectatingPeerId]
			local peer = S.latestPeersById[S.spectatingPeerId]
			local tCF = (v and v.targetCFrame) or (peer and peer._cf)
			local cam = workspace.CurrentCamera
			if tCF and cam then
				local cur = cam.CFrame
				local d = (cur.Position - tCF.Position).Magnitude
				local nextCF = (d > 45) and tCF or cur:Lerp(tCF, alpha)
				cam.CFrame = nextCF
				cam.Focus = nextCF * CFrame.new(0, 0, -20)
			end
		end
	end)

	task.spawn(function()
		while S.connected do
			if S.isBusy then task.wait(0.08); continue end
			local hadAct, needSnap = flushPendingChanges()
			if needSnap then pullSnapshot(false); task.wait(0.1); continue end

			local selIds = {}; for _, s in ipairs(Selection:Get()) do local sid = s:GetAttribute("_SyncId"); if sid then table.insert(selIds, sid) end end
			local cam = workspace.CurrentCamera
			local camPayload = nil
			if cam then
				local reportCF = S.spectatingPeerId and (cam.CFrame * CFrame.new(0, 2.5, 4.5)) or cam.CFrame
				local p, l = reportCF.Position, reportCF.LookVector
				local h = string.format("%.2f,%.2f,%.2f|%.2f,%.2f,%.2f", p.X, p.Y, p.Z, l.X, l.Y, l.Z)
				if h ~= S.lastCamHash then S.lastCamHash = h; camPayload = packCF(reportCF) end
			end
			local aId, aName = getActiveScriptInfo()

			local pRes, _, ms = httpRequest("POST", "/poll", {
				clientId = S.clientId, userId = S.userId, epoch = S.serverEpoch, name = getMyNick(), color = S.myColor,
				since = S.lastSeq, sinceChat = S.lastChatSeq, sinceTodos = S.lastTodosSeq, sinceHistory = S.lastHistorySeq,
				selectedIds = selIds, cameraCFrame = camPayload,
				activeScriptId = aId, activeScriptName = aName,
			})

			if pRes then
				S.consecutiveErrors = 0; UI.pingBadge.Text = tostring(ms) .. " ms"
				setStatus("Онлайн · " .. tostring((pRes.peers and #pRes.peers or 0) + 1) .. " в сети", THEME.Success)
				S.teamTestActive = (pRes.teamTestActive == true); S.testCount = tonumber(pRes.testPlayerCount) or 0; refreshTeamTestCard()

				if pRes.locks then
					S.remoteLocks = pRes.locks
					if aId ~= "" and S.remoteLocks[aId] and S.remoteLocks[aId].clientId ~= S.clientId then setLockBanner("«" .. aName .. "» занят: " .. tostring(S.remoteLocks[aId].name), true)
					elseif aId ~= "" then setLockBanner("Замок ваш: " .. aName, false) else setLockBanner("", false) end
				end

				if pRes.needSnapshot then pullSnapshot(false)
				else
					S.serverEpoch = pRes.epoch or S.serverEpoch; S.lastSeq = pRes.lastSeq or S.lastSeq
					if pRes.events and #pRes.events > 0 then hadAct = true; applyBatchOrdered(pRes.events, false) end
				end

				if pRes.peers then
					if #pRes.peers > 0 then hadAct = true end
					updateTeamTab(pRes.peers)
					updatePeerVisuals(pRes.peers)
				end
				if pRes.todos then S.lastTodosSeq = pRes.todosSeq or S.lastTodosSeq; renderTodosList(pRes.todos) end
				if pRes.history then S.lastHistorySeq = pRes.historySeq or S.lastHistorySeq; renderHistoryList(pRes.history) end

				if pRes.chat and #pRes.chat > 0 then
					S.lastChatSeq = pRes.lastChatSeq or S.lastChatSeq
					local newO = 0
					for _, m in ipairs(pRes.chat) do
						appendChatMessage(m)
						local mine = (m.clientId == S.clientId) or (S.userId > 0 and m.userId == S.userId)
						if not m.isSystem and not mine then newO += 1 end
					end
					if S.currentTab ~= "chat" and newO > 0 then S.unreadChat += newO; UI.tabChat.Text = "Чат·" .. tostring(S.unreadChat) end
				end

				local waitTime = S.spectatingPeerId and 0.05 or (hadAct and 0.08 or 0.20)
				task.wait(waitTime)
			else
				S.consecutiveErrors += 1; setStatus("Переподключение (" .. tostring(S.consecutiveErrors) .. ")...", THEME.Warning); UI.pingBadge.Text = "retry"
				task.wait(math.min(0.6 * S.consecutiveErrors, 2.0))
			end
		end
	end)
end

finishConnect = function(mode, pingRes, preloadedSnap, ms)
	S.awaitingConflict = false
	S.pendingConnect = nil
	S.isConnecting = false
	UI.conflictCard.Visible = false

	S.connected = true
	S.serverEpoch = pingRes.epoch or 0
	S.lastCamHash = ""
	S.teamTestActive = (pingRes.teamTestActive == true)
	S.testCount = tonumber(pingRes.testPlayerCount) or 0
	refreshTeamTestCard()

	S.lastSeq, S.lastChatSeq, S.lastTodosSeq, S.lastHistorySeq, S.unreadChat = 0, 0, 0, 0, 0
	UI.tabChat.Text = "Чат"; clearChatUI()
	UI.connectBtn.Text = "Отключиться"; UI.connectBtn.BackgroundColor3 = THEME.Danger
	UI.pingBadge.Text = tostring(ms or 0) .. " ms"
	saveSetting("MiniTC_Connected", true)

	if mode == "download" then
		clearAllWatchers()
		pullSnapshot(false, preloadedSnap)
		bindRoots(true)
	elseif mode == "upload" then
		clearAllWatchers()
		bindRoots(true)
		uploadFullScene(false)
		task.spawn(autoFixSceneArchivable)
	else
		bindRoots(false)
		setStatus("Онлайн · сервер пуст", THEME.Success)
		task.spawn(autoFixSceneArchivable)
	end

	startSyncLoop()
	refreshBackupsUI()
end

-- ===================== ОБРАБОТЧИКИ КНОПОК =====================
UI.conflictUploadBtn.MouseButton1Click:Connect(function()
	if not S.awaitingConflict or not S.pendingConnect or S.isConnecting then return end
	local data = S.pendingConnect
	S.isConnecting = true; S.awaitingConflict = false; S.pendingConnect = nil
	task.spawn(function() finishConnect("upload", data.ping, nil, data.ms) end)
end)

UI.conflictDownloadBtn.MouseButton1Click:Connect(function()
	if not S.awaitingConflict or not S.pendingConnect or S.isConnecting then return end
	local data = S.pendingConnect
	S.isConnecting = true; S.awaitingConflict = false; S.pendingConnect = nil
	task.spawn(function() finishConnect("download", data.ping, data.snap, data.ms) end)
end)

UI.conflictCancelBtn.MouseButton1Click:Connect(function() disconnectAll() end)

local function sendChat()
	if not S.connected then return end
	local txt = string.gsub(UI.chatInput.Text, "^%s*(.-)%s*$", "%1"); if txt == "" then return end
	UI.chatInput.Text = ""
	task.spawn(function() httpRequest("POST", "/chat", { clientId = S.clientId, userId = S.userId, name = getMyNick(), color = S.myColor, text = txt }) end)
end
UI.chatSendBtn.MouseButton1Click:Connect(sendChat)
UI.chatInput.FocusLost:Connect(function(e) if e then sendChat() end end)

local function addTodo()
	if not S.connected then return end
	local txt = string.gsub(UI.todoInput.Text, "^%s*(.-)%s*$", "%1"); if txt == "" then return end
	UI.todoInput.Text = ""
	task.spawn(function() local r = httpRequest("POST", "/todos/add", { name = getMyNick(), text = txt }); if r and r.todos then S.lastTodosSeq = r.todosSeq or S.lastTodosSeq; renderTodosList(r.todos) end end)
end
UI.todoAddBtn.MouseButton1Click:Connect(addTodo)
UI.todoInput.FocusLost:Connect(function(e) if e then addTodo() end end)

UI.createBackupBtn.MouseButton1Click:Connect(function()
	if not S.connected or S.isBusy then if not S.connected then setStatus("Сначала подключитесь!", THEME.Warning) end; return end
	UI.createBackupBtn.Text = "Сохраняю..."
	task.spawn(function()
		if S.syncTerrain then S.terrainScanAt = os.clock() end
		flushPendingChanges()
		local res, err = httpRequest("POST", "/backups/create", { clientId = S.clientId, name = getMyNick() })
		UI.createBackupBtn.Text = "+ Создать бэкап"
		if res and res.backups then renderBackupsList(res.backups); setStatus("Бэкап создан", THEME.Success) else setStatus(tostring(err), THEME.Danger) end
	end)
end)
UI.reloadBackupsBtn.MouseButton1Click:Connect(function() task.spawn(refreshBackupsUI) end)

UI.teamTestBtn.MouseButton1Click:Connect(function()
	if not S.connected then setStatus("Сначала подключитесь!", THEME.Warning); return end
	local ns = not (S.teamTestActive or S.testCount > 0)
	task.spawn(function()
		local res = httpRequest("POST", "/test/status", { clientId = S.clientId, name = getMyNick(), active = ns })
		if res then S.teamTestActive = (res.teamTestActive == true); S.testCount = tonumber(res.testPlayerCount) or 0; refreshTeamTestCard() end
	end)
end)

UI.connectBtn.MouseButton1Click:Connect(function()
	if S.connected or S.awaitingConflict then disconnectAll(); return end
	if S.isConnecting then return end

	S.isConnecting = true
	S.serverUrl = string.gsub(UI.urlBox.Text, "/+$", "")
	saveSetting("MiniTC_Url", S.serverUrl); saveSetting("MiniTC_Nick", getMyNick())
	setStatus("Подключение...", THEME.Warning)

	task.spawn(function()
		local res, err, ms = httpRequest("GET", "/ping")
		if not res then
			S.isConnecting = false
			saveSetting("MiniTC_Connected", false)
			setStatus("Ошибка: " .. tostring(err), THEME.Danger)
			return
		end

		if res.itemCount and res.itemCount > 0 then
			setStatus("Проверка карты...", THEME.Warning)
			local snap, sErr, sMs = httpRequest("GET", "/snapshot")
			if not snap then
				S.isConnecting = false
				saveSetting("MiniTC_Connected", false)
				setStatus("Ошибка: " .. tostring(sErr), THEME.Danger)
				return
			end

			local info = inspectSceneState(snap.items)
			S.isConnecting = false
			S.awaitingConflict = true
			S.pendingConnect = { ping = res, snap = snap, ms = sMs or ms }

			local localDesc = info.hasLocalMap
				and (tostring(info.totalLocal) .. " об." .. (info.hasTerrain and " + Terrain" or ""))
				or "пустой Baseplate"
			local serverDesc = info.serverRealCount > 0
				and (tostring(info.serverRealCount) .. " об.")
				or "пустая сцена"

			UI.conflictTitle.Text = info.hasLocalMap and "Открыта готовая карта" or "На сервере есть карта"
			UI.conflictDesc.Text = string.format("У вас: %s. На сервере: %s. Что сделать?", localDesc, serverDesc)
			styleChoiceCard(info.hasLocalMap)
			UI.conflictCard.Visible = true
			UI.connectBtn.Text = "Отменить"
			UI.connectBtn.BackgroundColor3 = THEME.SurfaceHover
			UI.pingBadge.Text = tostring(sMs or ms) .. " ms"
			setStatus("Выберите действие ниже", THEME.Warning)
			UI.switchTab("sync")
			UI.pageSync.CanvasPosition = Vector2.new(0, 0)
		else
			finishConnect("upload", res, nil, ms)
		end
	end)
end)

plugin.Unloading:Connect(function()
	disconnectAll()
	for _, tpl in pairs(S.meshCache) do
		if typeof(tpl) == "Instance" then pcall(function() tpl:Destroy() end) end
	end
	table.clear(S.meshCache)
	for _, tpl in pairs(DEFAULT_TEMPLATES) do
		if typeof(tpl) == "Instance" then pcall(function() tpl:Destroy() end) end
	end
	table.clear(DEFAULT_TEMPLATES)
end)