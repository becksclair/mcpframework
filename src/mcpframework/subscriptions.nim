import std/tables
import std/options
import std/asyncdispatch
import std/times
import json_serialization
import ./session

type
  SubscriptionId* = string
  
  SubscriptionKind* = enum
    skResource
    skPrompt
    
  Subscription* = object
    id*: SubscriptionId
    sessionId*: string
    kind*: SubscriptionKind
    resourceUri*: Option[string]  # For resource subscriptions
    promptName*: Option[string]   # For prompt subscriptions
    created*: int64  # timestamp
    
  ResourceChangeEvent* = object
    uri*: string
    changeType*: string  # "created", "updated", "deleted"
    data*: Option[JsonString]
    
  SubscriptionManager* = ref object
    subscriptions: Table[SubscriptionId, Subscription]
    sessionSubscriptions: Table[string, seq[SubscriptionId]]  # sessionId -> subscriptions
    resourceSubscriptions: Table[string, seq[SubscriptionId]]  # resourceUri -> subscriptions
    eventStore: EventStore
    nextId: int64

proc newSubscriptionManager*(eventStore: EventStore): SubscriptionManager =
  SubscriptionManager(
    subscriptions: initTable[SubscriptionId, Subscription](),
    sessionSubscriptions: initTable[string, seq[SubscriptionId]](),
    resourceSubscriptions: initTable[string, seq[SubscriptionId]](),
    eventStore: eventStore,
    nextId: 1
  )

proc generateSubscriptionId(sm: SubscriptionManager): SubscriptionId =
  result = "sub_" & $sm.nextId
  sm.nextId += 1

proc subscribe*(
  sm: SubscriptionManager, 
  sessionId: string, 
  kind: SubscriptionKind,
  resourceUri = none(string),
  promptName = none(string)
): SubscriptionId =
  let id = sm.generateSubscriptionId()
  let sub = Subscription(
    id: id,
    sessionId: sessionId,
    kind: kind,
    resourceUri: resourceUri,
    promptName: promptName,
    created: getTime().toUnix()
  )
  
  sm.subscriptions[id] = sub
  
  # Track by session
  if sessionId notin sm.sessionSubscriptions:
    sm.sessionSubscriptions[sessionId] = @[]
  sm.sessionSubscriptions[sessionId].add(id)
  
  # Track by resource if applicable
  if kind == skResource and resourceUri.isSome:
    let uri = resourceUri.get()
    if uri notin sm.resourceSubscriptions:
      sm.resourceSubscriptions[uri] = @[]
    sm.resourceSubscriptions[uri].add(id)
  
  return id

proc unsubscribe*(sm: SubscriptionManager, subscriptionId: SubscriptionId): bool =
  if subscriptionId notin sm.subscriptions:
    return false
    
  let sub = sm.subscriptions[subscriptionId]
  
  # Remove from session tracking
  if sub.sessionId in sm.sessionSubscriptions:
    let idx = sm.sessionSubscriptions[sub.sessionId].find(subscriptionId)
    if idx >= 0:
      sm.sessionSubscriptions[sub.sessionId].del(idx)
      
  # Remove from resource tracking if applicable
  if sub.kind == skResource and sub.resourceUri.isSome:
    let uri = sub.resourceUri.get()
    if uri in sm.resourceSubscriptions:
      let idx = sm.resourceSubscriptions[uri].find(subscriptionId)
      if idx >= 0:
        sm.resourceSubscriptions[uri].del(idx)
  
  # Remove the subscription itself
  sm.subscriptions.del(subscriptionId)
  return true

proc getSubscriptionsBySession*(sm: SubscriptionManager, sessionId: string): seq[Subscription] =
  result = @[]
  if sessionId in sm.sessionSubscriptions:
    for subId in sm.sessionSubscriptions[sessionId]:
      if subId in sm.subscriptions:
        result.add(sm.subscriptions[subId])

proc getSubscriptionsByResource*(sm: SubscriptionManager, resourceUri: string): seq[Subscription] =
  result = @[]
  if resourceUri in sm.resourceSubscriptions:
    for subId in sm.resourceSubscriptions[resourceUri]:
      if subId in sm.subscriptions:
        result.add(sm.subscriptions[subId])

proc clearSessionSubscriptions*(sm: SubscriptionManager, sessionId: string) =
  ## Remove all subscriptions for a session (e.g., when session ends)
  if sessionId in sm.sessionSubscriptions:
    let subscriptionIds = sm.sessionSubscriptions[sessionId]
    for subId in subscriptionIds:
      discard sm.unsubscribe(subId)
    sm.sessionSubscriptions.del(sessionId)

proc notifyResourceChange*(sm: SubscriptionManager, event: ResourceChangeEvent) {.async.} =
  ## Notify all subscribers of a resource change
  let subscriptions = sm.getSubscriptionsByResource(event.uri)
  
  for sub in subscriptions:
    # Create notification message as string
    var notificationStr = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/resources/updated\",\"params\":{\"uri\":\"" & 
      event.uri & "\",\"changeType\":\"" & event.changeType & "\""
    
    if event.data.isSome:
      notificationStr.add(",\"data\":" & string(event.data.get()))
    
    notificationStr.add("}}")
    
    # Send notification via event store
    discard sm.eventStore.append(sub.sessionId, "notification", notificationStr)

proc getSubscription*(sm: SubscriptionManager, subscriptionId: SubscriptionId): Option[Subscription] =
  if subscriptionId in sm.subscriptions:
    return some(sm.subscriptions[subscriptionId])
  return none(Subscription)

proc hasSubscription*(sm: SubscriptionManager, subscriptionId: SubscriptionId): bool =
  subscriptionId in sm.subscriptions