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
  CGrugModDir* = object
    name*: cstring
    dirs*: ptr UncheckedArray[CGrugModDir]
    dirsSize*: csize_t
    dirsCapacity: csize_t
    files*: ptr UncheckedArray[CGrugFile]
    filesSize*: csize_t
    filesCapacity: csize_t
    disabled: bool
    seen: bool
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
    is_mod: bool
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
  grugMods* {.importc: "grug_mods".}: CGrugModDir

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
proc enabled*(m: CGrugModDir): bool {.importc: "grug_is_mod_dir_enabled".}
proc setDisabled*(m: CGrugModDir) {.importc: "grug_set_mod_dir_disabled".}
proc setEnabled*(m: CGrugModDir) {.importc: "grug_set_mod_dir_enabled".}

proc `enabled=`*(m: CGrugModDir, val: bool) =
    if val: m.setEnabled()
    else: m.setDisabled()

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
  grugOnFnIds {.compileTime, genSym.}: Table[string, seq[string]]
  grugOnFnCTypes {.compileTime.}: Table[string, seq[NimNode]]

macro grugEntity*(name: static[string], p: untyped): NimNode =
  grugIdFields[name] = ""
  grugEntityNames[p[0][0].strVal] = name.cstring

  var count: int = 0
  var ids: seq[string]
  var cTypes: seq[NimNode]

  for i in p[2][2]:
    if i[1].kind == nnkProcTy:
      ids &= $i[0]
      cTypes &= newNimNode(nnkProcTy)
      cTypes[^1] &= newNimNode(nnkFormalParams)
      cTypes[^1][0] &= newEmptyNode()
      cTypes[^1][0] &= newNimNode(nnkIdentDefs)
      cTypes[^1][0][1] &= ident("self") 
      cTypes[^1][0][1] &= ident("pointer") 
      cTypes[^1][0][1] &= newEmptyNode()
      var first: bool = true
      for j in i[1][0][1..^1]:
        if first:
          first = false 
          continue
        cTypes[^1][0] &= j
      cTypes[^1].add quote do: {.stdcall.}
      count += 1
  
  grugOnFnIds[p[0][0].strVal] = ids
  grugOnFnCTypes[p[0][0].strVal] = cTypes

  let t = quote do: ptr array[`count`, pointer]

  p[2][2].add newNimNode(nnkIdentDefs)
    .add(ident("onFns"))
    .add(t)
    .add(newEmptyNode()) 

  return p

macro typeName(T: typedesc): string =
  return newStrLitNode(getTypeInst(T)[1].repr)

macro setOnFnField(r: untyped, p: untyped, typeName: static[string], idx: static[int]) =
  let name = ident(grugOnFnIds[typeName][idx])
  let baseType = grugOnFnCTypes[typeName][idx]

  result = quote do:
    let call = cast[`baseType`](`p`)
    `r`.`name` = proc(a: typeof(`r`)) {.closure.} =
      call(a.globals)
      
  var first: bool = true
  for j in baseType[0][1..^1]:
    if first:
      first = false 
      continue
    result[1][1][3] &= j
    result[1][1][6][0] &= j[0]

proc replaceNodes(ast: NimNode, what: NimNode, by: NimNode): NimNode =
  # Replace "what" ident node by "by"
  proc inspect(node: NimNode): NimNode =
    case node.kind:
    of {nnkIdent, nnkSym}:
      if node.eqIdent(what):
        return by
      return node
    of nnkEmpty:
      return node
    of nnkLiterals:
      return node
    else:
      var rTree = node.kind.newTree()
      for child in node:
        rTree.add inspect(child)
      return rTree
  result = inspect(ast)

macro staticFor*(idx: untyped{nkIdent}, start, stopEx: static int, body: untyped): untyped =
  result = newStmtList()
  for i in start ..< stopEx:
    result.add nnkBlockStmt.newTree(
      ident("unrolledIter_" & $idx & $i),
      body.replaceNodes(idx, newLit i)
    )

proc grugSpawn*[T](entityName: string): T =
  expandMacros:
    const typeName = typeName(T)
    when typeName notin grugEntityNames:
      static: error(fmt"expected entity of type {typeName} to exist" )

    const name = grugEntityNames[typeName]

    let file = grugGetEntityFile(entityName)
    if file == nil:
      raise newException(GrugError, &"{entityName} dosent exist")

    let entityKind = $file.entityKind
    if entityKind != $name:
      raise newException(GrugError, &"{entityName} is {entityKind} not {name}")

    result.globals = allocShared(file.globalsSize)
    file.initGlobalsFn(result.globals, result.id.GrugId)

    result.onFns = cast[typeof(result.onFns)](file.onFunctions)
    when result.onFns[].len > 0:
      staticFor i, 0, result.onFns[].len:
        setOnFnField(result, result.onFns[i], typeName, i)

macro grugGameFn*(name: static[string], p: untyped): untyped =
  let name = "game_fn_" & name
  p[4] = quote do: {.dynlib, exportc: `name`.}

  return p
