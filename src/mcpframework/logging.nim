import std/logging

type
  SessionLogLevel* = object
    level*: Level

proc newDefaultLogger*(): Logger = newConsoleLogger()

