--!native
--!optimize 2
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local types = require(script.Parent.Parent.types)
local read = require(script.Parent.read)
local bufferWriter = require(script.Parent.bufferWriter)

local alloc = bufferWriter.alloc
local u8 = bufferWriter.u8
local load = bufferWriter.load

-- All channelData is set to nil upon being sent which is why these are all optionals
local perPlayerReliable: { [Player]: types.channelData } = {}
local perPlayerUnreliable: { [Player]: types.channelData } = {}

-- Shared with: src/process/client.luau (Infeasible to split this into another file)
local function create()
	return {
		cursor = 0,
		size = 256,
		references = {},
		buff = buffer.create(256),
	}
end

local function dump(channel: types.channelData): (buffer, { unknown }?)
	local cursor = channel.cursor
	local dumpBuffer = buffer.create(cursor)

	buffer.copy(dumpBuffer, 0, channel.buff, 0, cursor)

	return dumpBuffer, if #channel.references > 0 then channel.references else nil
end
-- No longer shared

local globalReliable: types.channelData = create()
local globalUnreliable: types.channelData = create()

local function onServerEvent(player: Player, data, references)
	-- Only accept buffer data
	if not (typeof(data) == "buffer") then
		return
	end

	-- [AUDIT BN-1] Client data is untrusted. A malformed buffer (unknown packet ID, truncated value)
	-- used to throw inside the reader on every send, which an exploiter can spam. Drop the batch instead.
	-- The references table also comes from the client: inst/unknown values must be validated by listeners.
	if references ~= nil and typeof(references) ~= "table" then
		return
	end

	pcall(read, data, references, player)
end

local function playerAdded(player)
	if not perPlayerReliable[player] then
		perPlayerReliable[player] = create()
	end

	if not perPlayerUnreliable[player] then
		perPlayerUnreliable[player] = create()
	end
end

-- [AUDIT BN-2] Channels were never removed, so every player who ever joined kept two 256+ byte
-- buffers (and a reference to the Player) alive for the life of the server.
local function playerRemoving(player)
	perPlayerReliable[player] = nil
	perPlayerUnreliable[player] = nil
end

local serverProcess = {}

function serverProcess.sendAllReliable(id: number, writer: (value: any) -> (), data: { [string]: any })
	load(globalReliable)

	alloc(1)
	u8(id)
	writer(data)

	globalReliable = bufferWriter.export()
end

function serverProcess.sendAllUnreliable(id: number, writer: (value: any) -> (), data: { [string]: any })
	load(globalUnreliable)

	alloc(1)
	u8(id)
	writer(data)

	globalUnreliable = bufferWriter.export()
end

function serverProcess.sendPlayerReliable(
	player: Player,
	id: number,
	writer: (value: any) -> (),
	data: { [string]: any }
)
	-- [AUDIT BN-2] Sending to a player who left (or not yet added) used to create a channel that was
	-- never sent or freed. Skip instead.
	local channel = perPlayerReliable[player]
	if not channel then
		return
	end
	load(channel)

	alloc(1)
	u8(id)
	writer(data)

	perPlayerReliable[player] = bufferWriter.export()
end

function serverProcess.sendPlayerUnreliable(
	player: Player,
	id: number,
	writer: (value: any) -> (),
	data: { [string]: any }
)
	-- [AUDIT BN-2] Used to error on a player with no channel (left, or not yet added)
	local channel = perPlayerUnreliable[player]
	if not channel then
		return
	end
	load(channel)

	alloc(1)
	u8(id)
	writer(data)

	perPlayerUnreliable[player] = bufferWriter.export()
end

function serverProcess.start()
	local reliableRemote = Instance.new("RemoteEvent")
	reliableRemote.Name = "ByteNetReliable"
	reliableRemote.OnServerEvent:Connect(onServerEvent)
	reliableRemote.Parent = ReplicatedStorage

	local unreliableRemote = Instance.new("UnreliableRemoteEvent")
	unreliableRemote.Name = "ByteNetUnreliable"
	unreliableRemote.OnServerEvent:Connect(onServerEvent)
	unreliableRemote.Parent = ReplicatedStorage

	for _, player in Players:GetPlayers() do
		playerAdded(player)
	end

	Players.PlayerAdded:Connect(playerAdded)
	Players.PlayerRemoving:Connect(playerRemoving)

	RunService.Heartbeat:Connect(function()
		-- Check if the channel has anything before trying to send it
		if globalReliable.cursor > 0 then
			local b, r = dump(globalReliable)
			reliableRemote:FireAllClients(b, r)

			globalReliable.cursor = 0
			table.clear(globalReliable.references)
		end

		if globalUnreliable.cursor > 0 then
			local b, r = dump(globalUnreliable)
			unreliableRemote:FireAllClients(b, r)

			globalUnreliable.cursor = 0
			table.clear(globalUnreliable.references)
		end

		-- [AUDIT BN-2] Iterate the channel tables instead of indexing them by Players:GetPlayers(),
		-- which errored for a player whose PlayerAdded hadn't run yet
		for player, channel in perPlayerReliable do
			if channel.cursor > 0 then
				local b, r = dump(channel)
				reliableRemote:FireClient(player, b, r)

				channel.cursor = 0
				table.clear(channel.references)
			end
		end

		for player, channel in perPlayerUnreliable do
			if channel.cursor > 0 then
				local b, r = dump(channel)
				unreliableRemote:FireClient(player, b, r)

				channel.cursor = 0
				table.clear(channel.references)
			end
		end
	end)
end

return serverProcess
