import macros
import tables
import strformat

{.compile: "grug_c/grug.c".}
{.passL: "-rdynamic".}

type
  GrugRuntimeErrorType* {.size: sizeof(cint).} = enum
    reDivisionByZero
    reStackOverflow
    reTimeLimitExceeded
    reIntegerOverflow
    reGameFnError

  CFnGrugRuntimeErrorHandler* = proc(reason: cstring, error: GrugRuntimeErrorType, onFunctionName: cstring, onFunctionPath: cstring) {.cdecl.}
  CGrugError* {.bycopy.} = object
    msg*: array[420, char]
    path*: array[4096, char]
    grugCLineNumber*: cint
    hasChanged*: bool
  CGrugFile* {.bycopy.} = object
    name*: cstring
    entity*: cstring
    entityKind*: cstring
    dll*: pointer
    globalsSize*: csize_t
    initGlobalsFn*: proc(globals: pointer, id: GrugId) {.cdecl.}
    onFunctions*: ptr UncheckedArray[pointer]
    resourceMTimes: int64
    resourcesSize: csize_t
    seen: bool
  CGrugModified* {.bycopy.} = object
    path*: array[4096, char]
    oldDll*: pointer
    file*: CGrugFile
  CGrugModifiedResource* {.bycopy.} = object
    path*: array[4096, char]
    oldDll*: pointer
    file*: CGrugFile

  FnGrugRuntimeErrorHandler* = proc(reason: string, error: GrugRuntimeErrorType, onFunctionName: string, onFunctionPath: string) {.closure.}

  GrugResourceKind* = enum
    grkScript
    grkResource

  GrugModifiedResource* = object
    path*: string
    case kind*: GrugResourceKind
    of grkScript:
      oldDll*: pointer
      scriptFile*: CGrugFile
    of grkResource:
      discard

  GrugError* = object of CatchableError
  GrugId* = uint64
  GrugGlobals* = pointer

var
  grugError* {.importc: "grug_error".}: CGrugError
  grugModified* {.importc: "grug_reloads".}: array[6969, CGrugModified]
  grugModifiedSize* {.importc: "grug_reloads_size".}: csize_t
  grugModifiedResource* {.importc: "grug_resource_reloads".}: array[6969, CGrugModifiedResource]
  grugModifiedResourceSize* {.importc: "grug_resource_reloads_size".}: csize_t

template raiseGrugException =
  let tmp = cast[cstring](addr grugError.msg[0])
  raise newException(GrugError, $tmp)

# grug bindings
proc grugInit*(
  errorHandler: CFnGrugRuntimeErrorHandler,
  modApiJsonPath: cstring,
  modsDirPath: cstring,
  dllDirPath: cstring,
  onFunctionTimeLimitMs: uint64,
): bool {.importc: "grug_init", raises: [].}

# nim helpers
var nimErrorHandler: FnGrugRuntimeErrorHandler

proc errorHandlerWrapper(reason: cstring, error: GrugRuntimeErrorType, onFunctionName: cstring, onFunctionPath: cstring) {.cdecl.} =
  nimErrorHandler(
    $reason,
    error,
    $onFunctionName,
    $onFunctionPath,
  )


proc grugInit*(
  errorHandler: FnGrugRuntimeErrorHandler,
  apiJsonPath: cstring,
  modsDirPath: cstring,
  dllDirPath: cstring,
  onFunctionTimeLimitMs: uint64,
) {.raises: [GrugError].} =
  nimErrorHandler = errorHandler
  if grugInit(
    errorHandlerWrapper,
    apiJsonPath,
    modsDirPath,
    dllDirPath,
    onFunctionTimeLimitMs,
  ): raiseGrugException

proc grugRegenerateModifiedMods*(): bool {.importc: "grug_regenerate_modified_mods".}

iterator grugRegenerateModifiedMods*(): GrugModifiedResource {.raises: [GrugError].} =
  if grugRegenerateModifiedMods():
    if grugError.hasChanged:
      raiseGrugException

  for i in 0..<grugModifiedSize:
    yield GrugModifiedResource(
      path: $cast[cstring](addr grugModified[i].path[0]),
      kind: grkScript,
      oldDll: grugModified[i].oldDll,
      scriptFile: grugModified[i].file,
    )
  for i in 0..<grugModifiedResourceSize:
    yield GrugModifiedResource(
      path: $cast[cstring](addr grugModifiedResource[i].path[0]),
      kind: grkResource,
    )

proc grugGetEntityFile(name: cstring): ptr CGrugFile {.importc: "grug_get_entity_file".}

var
  grugEntityNames {.compileTime, genSym.}: Table[string, cstring]
  grugIdFields {.compileTime, gensym.}: Table[string, string]

macro grugEntity*(name: static[string], p: untyped): NimNode =
  grugIdFields[name] = ""
  grugEntityNames[p[0][0].strVal] = name.cstring

  return p

macro typeName(T: typedesc): string =
  return newStrLitNode(getTypeInst(T)[1].repr)

proc grugSpawn*[T](entityName: string): T =
  const typeName = typeName(T)
  when typeName notin grugEntityNames:
    static: error(&"expected entity of type {typeName} to exist" )

  const name = grugEntityNames[typeName]

  let file = grugGetEntityFile(entityName)
  if file == nil:
    raise newException(GrugError, &"{entityName} dosent exist")

  let entityKind = $file.entityKind
  if entityKind != $name:
    raise newException(GrugError, &"{entityName} is {entityKind} not {name}")

  result.globals = allocShared(file.globalsSize)
  file.initGlobalsFn(result.globals, result.id.GrugId)

  var p: proc(globals: pointer) {.stdcall.} = cast[proc(globals: pointer){.stdcall.}](file.onFunctions[0])
  result.onSpawn = proc(self: T) = p(self.globals)

macro grugGameFn*(name: static[string], p: untyped): untyped =
  let name = "game_fn_" & name
  p[4] = quote do: {.dynlib, exportc: `name`.}

  return p
