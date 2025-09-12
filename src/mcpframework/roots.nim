import std/strutils
import std/os

type Roots* = ref object
  allow*: seq[string]

proc normalizePath*(p: string): string =
  result = p
  try:
    result = expandFilename(normalizedPath(p))
  except CatchableError:
    discard

proc isAllowed*(r: Roots, path: string): bool =
  let np = normalizePath(path)
  for base in r.allow:
    let nb = normalizePath(base)
    # Ensure the path is actually within the base directory
    # Use DirSep to prevent partial matches like "/home/user" matching "/home/username"
    if np == nb or (np.startsWith(nb) and (nb.endsWith(DirSep) or np[nb.len] == DirSep)):
      return true
  return false

proc replaceAll*(r: Roots, newRoots: seq[string]) =
  r.allow = @[]
  for x in newRoots:
    r.allow.add normalizePath(x)

proc newRoots*(initial: seq[string] = @[]): Roots =
  var lst: seq[string] = @[]
  for it in initial:
    lst.add normalizePath(it)
  Roots(allow: lst)

