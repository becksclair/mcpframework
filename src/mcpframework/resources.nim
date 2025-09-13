import std/tables
import std/options
import std/asyncdispatch
import std/strutils
import std/times
import json_serialization
import ./registry
import ./subscriptions

type
  ResourceState* = object
    uri*: string
    version*: int64
    lastModified*: int64
    checksum*: Option[string]  # For change detection
    data*: Option[JsonString]  # Cached data
    
  ResourceManager* = ref object
    states: Table[string, ResourceState]
    subscriptionManager: SubscriptionManager
    registry: CapabilityRegistry

proc newResourceManager*(
  subscriptionManager: SubscriptionManager,
  registry: CapabilityRegistry
): ResourceManager =
  ResourceManager(
    states: initTable[string, ResourceState](),
    subscriptionManager: subscriptionManager,
    registry: registry
  )

proc calculateChecksum*(data: string): string =
  ## Simple checksum calculation for change detection
  ## In production, could use SHA256 or similar
  var hash = 0
  for c in data:
    hash = hash * 31 + ord(c)
  return $abs(hash)

proc getResourceState*(rm: ResourceManager, uri: string): Option[ResourceState] =
  if uri in rm.states:
    return some(rm.states[uri])
  return none(ResourceState)

proc updateResourceState*(
  rm: ResourceManager, 
  uri: string, 
  data: JsonString,
  notify = true
) {.async.} =
  ## Update resource state and notify subscribers of changes
  let checksum = calculateChecksum(string(data))
  let now = getTime().toUnix()
  
  var changeType = "updated"
  let existingState = rm.getResourceState(uri)
  
  if existingState.isNone:
    changeType = "created"
  elif existingState.get().checksum.isSome and existingState.get().checksum.get() == checksum:
    # No actual change detected
    return
  
  let newState = ResourceState(
    uri: uri,
    version: if existingState.isSome: existingState.get().version + 1 else: 1,
    lastModified: now,
    checksum: some(checksum),
    data: some(data)
  )
  
  rm.states[uri] = newState
  
  if notify:
    let event = ResourceChangeEvent(
      uri: uri,
      changeType: changeType,
      data: some(data)
    )
    await rm.subscriptionManager.notifyResourceChange(event)

proc deleteResource*(rm: ResourceManager, uri: string, notify = true) {.async.} =
  ## Mark a resource as deleted and notify subscribers
  if uri in rm.states:
    rm.states.del(uri)
    
    if notify:
      let event = ResourceChangeEvent(
        uri: uri,
        changeType: "deleted",
        data: none(JsonString)
      )
      await rm.subscriptionManager.notifyResourceChange(event)

proc listResources*(
  rm: ResourceManager, 
  namespace: Option[string] = none(string),
  page = 0,
  pageSize = 50
): JsonString =
  ## List resources with optional namespace filtering and pagination
  var resources: seq[ResourceSpec] = @[]
  
  # Get resources from registry
  for resource in rm.registry.resources:
    if namespace.isNone or resource.namespace == namespace.get():
      resources.add(resource)
  
  # Apply pagination
  let start = page * pageSize
  let stop = min(start + pageSize, resources.len)
  let paginatedResources = if start < resources.len: resources[start..<stop] else: @[]
  
  # Build response as string
  var response = "{\"resources\":["
  var first = true
  
  for resource in paginatedResources:
    if not first: response.add(",")
    first = false
    
    let state = rm.getResourceState(resource.templateUri.get(""))
    response.add("{\"uri\":\"" & resource.templateUri.get("") & "\"")
    response.add(",\"name\":\"" & resource.namespace & "\"")
    response.add(",\"mimeType\":\"application/json\"")
    
    if state.isSome:
      response.add(",\"version\":" & $state.get().version)
      response.add(",\"lastModified\":" & $state.get().lastModified)
    
    response.add("}")
  
  response.add("],\"pagination\":{")
  response.add("\"page\":" & $page)
  response.add(",\"pageSize\":" & $pageSize)
  response.add(",\"total\":" & $resources.len)
  response.add(",\"hasMore\":" & $(stop < resources.len))
  response.add("}}")
  
  return JsonString(response)

proc getResource*(rm: ResourceManager, uri: string): Option[JsonString] =
  ## Get a specific resource by URI
  let state = rm.getResourceState(uri)
  if state.isSome and state.get().data.isSome:
    return state.get().data
  
  # Fallback: try to generate from registry
  for resource in rm.registry.resources:
    let templateUri = resource.templateUri.get("")
    if templateUri == uri or (templateUri.contains("{") and uri.startsWith(templateUri.split("{")[0])):
      if resource.listProvider.isSome:
        # Call the provider to get data
        try:
          let data = resource.listProvider.get()(0, 1)  # Get first item as sample
          return some(data)
        except CatchableError:
          continue
  
  return none(JsonString)

proc subscribeToResource*(
  rm: ResourceManager, 
  sessionId: string, 
  uri: string
): SubscriptionId =
  ## Subscribe to resource changes
  return rm.subscriptionManager.subscribe(
    sessionId, 
    skResource, 
    resourceUri = some(uri)
  )

proc unsubscribeFromResource*(
  rm: ResourceManager, 
  subscriptionId: SubscriptionId
): bool =
  ## Unsubscribe from resource changes
  return rm.subscriptionManager.unsubscribe(subscriptionId)

proc refreshResource*(rm: ResourceManager, uri: string) {.async.} =
  ## Manually refresh a resource (useful for polling-based resources)
  for resource in rm.registry.resources:
    let templateUri = resource.templateUri.get("")
    if templateUri == uri or (templateUri.contains("{") and uri.startsWith(templateUri.split("{")[0])):
      if resource.listProvider.isSome:
        try:
          let data = resource.listProvider.get()(0, resource.pageSize)
          await rm.updateResourceState(uri, data)
        except CatchableError:
          # Resource provider failed, potentially delete the resource
          await rm.deleteResource(uri)
        break

proc getAllResourceStates*(rm: ResourceManager): seq[ResourceState] =
  ## Get all resource states for debugging/monitoring
  result = @[]
  for state in rm.states.values:
    result.add(state)