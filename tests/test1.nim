# This is just an example to get you started. You may wish to put all of your
# tests into a single file, or separate them into multiple `test1`, `test2`
# etc. files (better names are recommended, just make sure the name starts with
# the letter 't').
#
# To run these tests, simply execute `nimble test`.

import unittest
import macros
import os

import grug

suite "basic grug tests":
  discard execShellCmd("rm -rf tests/mod_dlls")

  test "grug init":
    grugInit(
      proc (reason: string, error: GrugRuntimeErrorType, onFunctionName: string, onFunctionPath: string) {.closure.} =
        discard,
      "tests/test_api.json",
      "tests/mods",
      "tests/mod_dlls",
      500,
    )

  test "update grug mods":
    for modified in grugRegenerateModifiedMods():
      case modified.kind:
      of grkScript:
        echo modified.path
        echo modified.scriptFile.entity
      of grkResource:
        echo modified.path

  test "get entity on functions":
    proc log(input: cstring) {.grugGameFn: "log".} =
      echo "GRUG: " & $input

    type
      TestEntityId = distinct GrugId
      TestEntity {.grugEntity: "test".} = object
        onSpawn: proc(self: TestEntity)
        onDespawn: proc(self: TestEntity)

        globals: GrugGlobals
        id: TestEntityId

    let e = grugSpawn[TestEntity]("a:a")
    e.onSpawn(e)
