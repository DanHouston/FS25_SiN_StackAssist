-- Client requests are executed by the server so physics and object ownership
-- remain authoritative in multiplayer.
StackAssistTransferEvent = {}
local StackAssistTransferEvent_mt = Class(StackAssistTransferEvent, Event)
InitEventClass(StackAssistTransferEvent, "StackAssistTransferEvent")

function StackAssistTransferEvent.emptyNew()
    return Event.new(StackAssistTransferEvent_mt)
end

function StackAssistTransferEvent.new(trailer, source)
    local self = StackAssistTransferEvent.emptyNew()
    self.trailer, self.source = trailer, source
    return self
end

function StackAssistTransferEvent:readStream(streamId, connection)
    self.trailer = NetworkUtil.readNodeObject(streamId)
    self.source = NetworkUtil.readNodeObject(streamId)
    self:run(connection)
end

function StackAssistTransferEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.trailer)
    NetworkUtil.writeNodeObject(streamId, self.source)
end

function StackAssistTransferEvent:run(connection)
    if self.trailer ~= nil and self.source ~= nil and connection ~= nil and not connection:getIsServer() then
        StackAssist.transfer(self.trailer, self.source)
    end
end
