import std/tables
import std/options
import std/strutils
import std/times

type
  SessionId* = string

  Event* = object
    id*: int64
    data*: string
    eventType*: string

  EventStore* = ref object
    ## In-memory event store keyed by session
    events: Table[SessionId, seq[Event]]
    nextId: int64

proc newEventStore*(): EventStore =
  EventStore(events: initTable[SessionId, seq[Event]](), nextId: 1)

proc append*(es: EventStore, sid: SessionId, eventType, data: string): int64 =
  var list = es.events.getOrDefault(sid, @[])
  let eid = es.nextId
  es.nextId = es.nextId + 1
  list.add Event(id: eid, data: data, eventType: eventType)
  es.events[sid] = list
  return eid

proc sliceFrom*(es: EventStore, sid: SessionId, lastEventId: int64): seq[Event] =
  let list = es.events.getOrDefault(sid, @[])
  for e in list:
    if e.id > lastEventId:
      result.add e

proc clear*(es: EventStore, sid: SessionId) =
  es.events.del(sid)
