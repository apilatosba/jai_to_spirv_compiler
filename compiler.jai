//
// the compiler: turns the typechecked jai code of the shaders into spirv. it runs in the metaprogram, import the module with METAPROGRAM = true.
//

#import "Compiler";
#import "Hash_Table";
#import "Queue";
#import "Hash";
#import "File";
#import "Process";
#import "SpirvTools";

ProcessMessage :: (message: *Message) {
   if message.kind == {
      case .TYPECHECKED; {
         mt := cast(*Message_Typechecked) message;
         for mt.procedure_headers {
            if (IsProcedureShaderEntryPoint(it.expression)) {
               TableAdd(*entryPoints, it.expression, .{});
               CreateFunctionDependencyEntryIfNotExists(*functionDependencyTable, it.expression);
            } else {
               // instead of adding every function here like this, do, i think, traverse the entry points
               // and look for procedure calls and only recurse to them and only add them.
               //       - apila, 09/06/26
               for it.expression.arguments {
                  TableAdd(*userFunctionArguments, it, .{});
               }
            }
         }

         for mt.structs {
            if (it.expression.defined_type != null) TableAddIfNotExists(*structDefinitions, it.expression.defined_type, it.expression);
         }

         for mt.declarations {
            if (it.expression.flags & .IS_CONSTANT) {
               TableAdd(*globalConstantDeclarations, it.expression, .{});
            }

            // the following doesnt work:
            //    if (starts_with(it.expression.enclosing_load.enclosing_import.module_name, MODULE_NAME));
            // because the variables are "#insert #run ..." so the "module_name" is an empty string.
            // jai thinks it comes from a string, not from the module it is written in.
            // for that reason i think detecting variables via a note is a better approach than detecting by its name.
            //          - apila, 19/09/26
            //
            // so the variables of this module have the intrinsic note. the program can have its own variables with these names (the cpu code is compiled
            // in the same workspace as the shaders with VulkanJai2), those are skipped.
            if (!HasIntrinsicNote(it.expression)) continue;
            if (!(it.expression.flags & .IS_GLOBAL)) continue; // a member of spirvIntrinsics, see FindIntrinsicVariables

            // spirvIntrinsics, its members are found when they are needed (see FindIntrinsicVariables)
            if (it.expression.name == INTRINSICS_VARIABLE_NAME) {
               assert(intrinsicsDeclaration == null);
               intrinsicsDeclaration = it.expression;
               continue;
            }

            RegisterIntrinsicVariable(it.expression);
         }
      }

      // i rely on .COMPLETE message being reported only once per workspace. the code below should get executed only once.    - apila, 23/05/26
      case .COMPLETE; {
         mc := cast(*Message_Complete) message;
         if (mc.error_code != .NONE) return;

         AssertModuleVariablesFound();

         for _, header: entryPoints {
            // top tier formatting right there
                                            shaderType, workgroupSize, maxVertices, maxPrimitives, topology := GetParametersFromNotes(header.notes);
            spirv, untypechecked := CompileToSpirv(header, shaderType, workgroupSize, maxVertices, maxPrimitives, topology);
            if (untypechecked != null)  assert(false, "the body of % is not typechecked. loc: %", untypechecked.name, GetLocationString(untypechecked));

            buildOptions := GetBuildOptions(message.workspace);
            fileName := sprint("%.spv", header.name);
            outputPath := path_join(buildOptions.buildFolder, fileName);
            write_entire_file(outputPath, spirv.data, spirv.count);

            if (buildOptions.optimize)  Optimize(buildOptions, outputPath);
         }
      }
   }
}

HasIntrinsicNote :: (declaration: *Code_Declaration) -> bool {
   for declaration.notes  if (it.text == INTRINSIC_NOTE_NAME) return true;
   return false;
}

// a variable of this module that the backend knows (the push data variables, and the members of spirvIntrinsics: images, meshvertices, workgroupid...)
RegisterIntrinsicVariable :: (declaration: *Code_Declaration) {
   identifier: Identifier = .{ type = .Variable, variable = .{ declaration = declaration } };

   if declaration.name == {
      case MESH_VERTICES_NAME;
         assert(meshVerticesVariableIdentifier.type == .Invalid);
         meshVerticesVariableIdentifier = identifier;
         return;

      case MESH_PRIMITIVES_NAME;
         assert(meshPrimitivesVariableIdentifier.type == .Invalid);
         meshPrimitivesVariableIdentifier = identifier;
         return;

      case IMAGE_HEAP_VARIABLE_NAME;
         assert(imageHeapVariableIdentifier.type == .Invalid);
         imageHeapVariableIdentifier = identifier;
         return;

      case SAMPLER_HEAP_VARIABLE_NAME;
         assert(samplerHeapVariableIdentifier.type == .Invalid);
         samplerHeapVariableIdentifier = identifier;
         return;

      case MESH_PIPELINE_PUSH_DATA_VARIABLE_NAME;
         assert(meshPipelinePushDataVariableIdentifier.type == .Invalid);
         meshPipelinePushDataVariableIdentifier = identifier;
         return;

      case RTX_PIPELINE_PUSH_DATA_VARIABLE_NAME;
         assert(rtxPipelinePushDataVariableIdentifier.type == .Invalid);
         rtxPipelinePushDataVariableIdentifier = identifier;
         return;

      case COMPUTE_PIPELINE_PUSH_DATA_VARIABLE_NAME;
         assert(computePipelinePushDataVariableIdentifier.type == .Invalid);
         computePipelinePushDataVariableIdentifier = identifier;
         return;
   }

   for indices, indicesIndex: MESH_PRIMITIVE_INDICES {
      if (declaration.name != indices.name) continue;

      assert(meshPrimitiveIndicesIdentifiers[indicesIndex].type == .Invalid);
      meshPrimitiveIndicesIdentifiers[indicesIndex] = identifier;
      return;
   }

   for builtin, builtinIndex: BUILTIN_VARIABLES {
      if (declaration.name != builtin.name) continue;

      assert(builtinVariableIdentifiers[builtinIndex].type == .Invalid);
      builtinVariableIdentifiers[builtinIndex] = identifier;
      return;
   }

   assert(false, "% is a variable of this module that the compiler doesnt know. loc: %", declaration.name, GetLocationString(declaration));
}

//
// the variables of spirvIntrinsics are its members (see SpirvIntrinsics), the compiler resolves meshvertices (with using spirvIntrinsics;) to the declaration of the member.
// they are registered like the global variables of the module were, from the struct. most are declared by #insert, they are in the expansion of the insert.
// the struct is typechecked with the declaration of spirvIntrinsics, so it is in structDefinitions by the time a shader is compiled.
//
FindIntrinsicVariables :: () {
   if (intrinsicVariablesFound) return;

   assert(intrinsicsDeclaration != null, "the declaration of % was not typechecked", INTRINSICS_VARIABLE_NAME);
   assert(intrinsicsDeclaration.type != null && intrinsicsDeclaration.type.type == .STRUCT, "%", INTRINSICS_VARIABLE_NAME);
   found, cs := table_find(*structDefinitions, cast(*Type_Info_Struct) intrinsicsDeclaration.type);
   assert(found, "the struct of % was not typechecked", INTRINSICS_VARIABLE_NAME);

   Visit :: (node: *Code_Node) {
      if node.kind == {
         case .BLOCK;
            for (cast(*Code_Block) node).statements  Visit(it);

         case .DIRECTIVE_INSERT;
            insert := cast(*Code_Directive_Insert) node;
            assert(insert.expansion != null, "an #insert of % is not expanded. loc: %", INTRINSICS_VARIABLE_NAME, GetLocationString(node));
            Visit(insert.expansion);

         case .DECLARATION;
            declaration := cast(*Code_Declaration) node;
            if (declaration.flags & .IS_CONSTANT) return;
            assert(HasIntrinsicNote(declaration), "the member % of % doesnt have the % note. loc: %", declaration.name, INTRINSICS_VARIABLE_NAME, INTRINSIC_NOTE_NAME, GetLocationString(declaration));
            RegisterIntrinsicVariable(declaration);
      }
   }

   Visit(cs.block);
   intrinsicVariablesFound = true;
}

// spirvIntrinsics, see FindIntrinsicVariables
intrinsicsDeclaration:     *Code_Declaration;
intrinsicVariablesFound:   bool;

// spirvIntrinsics itself. it is not a value: spirvIntrinsics.x is x (see IsScopeAccess), using spirvIntrinsics; does nothing (the compiler resolves the names to the members)
IsIntrinsicsVariable :: (node: *Code_Node) -> bool {
   return node != null && node.kind == .IDENT && intrinsicsDeclaration != null && (cast(*Code_Ident) node).resolved_declaration == intrinsicsDeclaration;
}

BuildOptions :: struct {
   buildFolder: string = ".";

   // runs spirv-opt -O on the output of each entry point (the optimizations are not done by this compiler). spirv-opt has to be installed.
   optimize:      bool   = false;
   spirvOptPath:  string = "spirv-opt";
}

// the file is replaced by its optimized version.
// the inputs and outputs of the shader are kept even if they are unused, so the stages still match each other like the unoptimized shaders do.
Optimize :: (buildOptions: BuildOptions, path: string) {
   result, output, errors := run_command(
      buildOptions.spirvOptPath,
      "-O",
      "--preserve-interface",
      "--target-env=vulkan1.4",
      "--scalar-block-layout",
      "--relax-block-layout",
      path,
      "-o",
      path,
      capture_and_return_output = true,
   );

   assert(result.type != .FAILED_TO_LAUNCH, "couldnt run spirv-opt (\"%\"). install it, or set spirvOptPath in the BuildOptions to where it is.", buildOptions.spirvOptPath);
   assert(result.type == .EXITED && result.exit_code == 0, "spirv-opt failed on %:\n%\n%", path, output, errors);
}

GetBuildOptions :: (w: Workspace) -> BuildOptions {
   options, newlyAdded := find_or_add(*workspaceToBuildOptions, w);
   if (newlyAdded) {
      options.* = .{};
   }

   return options.*;
}

SetBuildOptions :: (options: BuildOptions, w: Workspace) {
   table_set(*workspaceToBuildOptions, w, options);
}

// compiles one entry point, for a metaprogram that finds the entry points itself instead of from the notes (VulkanJai2 finds them from the calls of its Create...Pipeline functions).
// the parameters are what the notes of an entry point say: the workgroup size is for the compute, task and mesh shaders, maxVertices, maxPrimitives and topology for the mesh shaders.
// every TYPECHECKED message of the workspace has to be given to ProcessMessage before (call this at TYPECHECKED_ALL_WE_CAN).
// the same header can be compiled more than once (with a different workgroup size for example).
//
// if the body of the entry point or of a procedure it calls is not typechecked, nothing is compiled and that procedure is returned.
// it has an error that jai reports when the metaprogram is done (an undefined name...), so dont report one yourself, let the compilation go on and fail with it.
CompileEntryPoint :: (header: *Code_Procedure_Header, type: ShaderType, workgroupSize: [3] u32 = .[1, 1, 1], maxVertices: u32 = 0, maxPrimitives: u32 = 0, topology := PrimitiveTopology.Triangles) -> [] u8, untypechecked: *Code_Procedure_Header {
   AssertModuleVariablesFound();
   for workgroupSize  assert(it > 0, "workgroupSize: %, every dimension has to be greater than zero", workgroupSize);

   // ProcessMessage took it for a user function since it has no notes. the arguments of the entry point are not passed like the arguments of a user function.
   // this assumes the entry point is not also called as a function by a shader.
   for header.arguments  table_remove(*userFunctionArguments, it);
   CreateFunctionDependencyEntryIfNotExists(*functionDependencyTable, header);

   // an assert that fails tells where in the shader it is
   compilingEntryPoint = header;
   compilingNode = null;
   previousAssertionFailed = context.assertion_failed;
   compilerContext := context;
   compilerContext.assertion_failed = ReportFailedAssertion;

   spirv: [] u8;
   untypechecked: *Code_Procedure_Header;
   push_context compilerContext {
      spirv, untypechecked = CompileToSpirv(header, type, workgroupSize, maxVertices, maxPrimitives, topology);
   }
   return spirv, untypechecked;
}

#scope_module

compilingEntryPoint:     *Code_Procedure_Header;
compilingNode:           *Code_Node; // the innermost node that is being typed or generated
previousAssertionFailed: type_of(context.assertion_failed);

ReportFailedAssertion :: (loc: Source_Code_Location, message: string) -> bool {
   // most messages have the location already
   if (contains(message, "loc: "))  return previousAssertionFailed(loc, message);

   if (compilingNode == null)  return previousAssertionFailed(loc, tprint("% (while compiling the shader %)", message, compilingEntryPoint.name));
   return previousAssertionFailed(loc, tprint("% (while compiling the shader %, kind: %, loc: %)", message, compilingEntryPoint.name, compilingNode.kind, GetLocationString(compilingNode)));
}

GetResourceFunction :: (name: string) -> *ResourceFunction {
   for * RESOURCE_FUNCTIONS  if (it.name == name) return it;
   return null;
}

// the opaque types of local variables, they cant be copied or initialized
IsRayQueryOrHitObject :: (type: *Type_Info) -> bool {
   return CompareType(type, cast(*Type_Info) RayQuery) || CompareType(type, cast(*Type_Info) HitObject);
}

// a procedure whose calls are generated as an instruction instead of a function: the ones of this module (noted @intrinsic), and the overloads of the Math module that are the math intrinsics (see MATH_MODULE_INTRINSICS)
IsIntrinsicProcedure :: (header: *Code_Procedure_Header) -> bool {
   if (header.notes.count > 0 && header.notes[0].text == INTRINSIC_NOTE_NAME) return true;
   if (!IsFromMathModule(header) || !array_find(MATH_MODULE_INTRINSICS, header.name)) return false;

   // the f32 overload. the others (float64, Vector3...) are not intrinsics, the f32xN ones of this module are
   tip := cast(*Type_Info_Procedure) header.type;
   isF32Overload := tip.return_types.count == 1 && (CompareType(tip.return_types[0], type_info(f32)) || CompareType(tip.return_types[0], type_info(bool)));
   for tip.argument_types  if (!CompareType(it, type_info(f32))) isF32Overload = false;
   assert(isF32Overload, "this overload of % of the Math module is not supported in a shader, only the f32 one is (the math intrinsics are f32, f32xN and s32). loc: %", header.name, GetLocationString(header));
   return true;
}

IsFromMathModule :: (node: *Code_Node) -> bool {
   file := node.location.enclosing_load;
   return file != null && file.enclosing_import != null && file.enclosing_import.module_name == "Math";
}

GetRayQueryIntrinsic :: (name: string) -> *RayQueryIntrinsic {
   for * RAY_QUERY_INTRINSICS  if (it.name == name) return it;
   return null;
}

// the functions of RAY_QUERY_INTRINSICS: the query, then the arguments (the committed argument becomes the intersection operand)
GenerateRayQueryIntrinsic :: (data: *CompilationData, op: SpvOp, intersection: RayQueryIntersection, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, spirvType: **Type_Info) -> SSAId {
   RequireRayQuery(data);
   if (op == .RayQueryGetIntersectionTriangleVertexPositionsKHR) {
      RequireCapability(data, .RayQueryPositionFetchKHR);
      RequireExtension(data, "SPV_KHR_ray_tracing_position_fetch");
   }
   arguments := cpc.arguments_sorted;
   procedureType := cast(*Type_Info_Procedure) header.type;

   operands: [..] Any;
   operands.allocator = temp;

   resultSSAId: SSAId;
   if (procedureType.return_types.count > 0) {
      resultType := procedureType.return_types[0];
      spirvType.* = resultType;
      resultSSAId = GetNextSSAId(data);
      array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = resultType }), resultSSAId);
   }

   querySpirvType: *Type_Info;
   querySSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, spirvType = *querySpirvType);
   assert(querySpirvType != null && querySpirvType.type == TYPE_INFO_POINTER_TAG && CompareType((cast(*TypeInfoPointer) querySpirvType).pointerTo, cast(*Type_Info) RayQuery), "the first argument of % is the address of a RayQuery variable. loc: %", header.name, GetLocationString(cpc));
   array_add(*operands, ac(querySSAId));

   first := 1;
   if intersection == {
      case .Committed; #through;
      case .Candidate;
         committed := intersection == .Committed;
         array_add(*operands, GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx committed, bitSize = 32 } }));

      case .Argument;
         value, isConstant := EvaluateConstant(data, arguments[1]);
         assert(isConstant && value.kind == .Bool, "the committed argument of % must be a constant. loc: %", header.name, GetLocationString(arguments[1]));
         array_add(*operands, GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx value._bool, bitSize = 32 } }));
         first = 2;
   }

   for first..arguments.count - 1 {
      if (header.arguments[it].name == TLAS_PARAMETER_NAME) {
         array_add(*operands, ac(GenerateTlasFromAddress(data, arguments[it], general, function, currentFunction)));
         continue;
      }

      argumentSSAId := GenerateInstructions(data, arguments[it], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[it].type });
      array_add(*operands, ac(argumentSSAId));
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, .. operands);
   return resultSSAId;
}

//
// the functions that trace (TraceRay, RayQueryInitialize, HitObjectTraceRay and HitObjectTraceReorderExecute) take the device address of the tlas as a u64 in the parameter named tlas.
// a tlas is not in a heap. spirv wants an OpTypeAccelerationStructureKHR so the address is converted right where the function is called.
//
GenerateTlasFromAddress :: (data: *CompilationData, address: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> SSAId {
   addressSSAId := GenerateInstructions(data, address, general, function, currentFunction, .{ spirvShouldHaveBeenType = type_info(u64) });

   tlasSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ConvertUToAccelerationStructureKHR, GetSSAId(data, .{ type = ._Type, _type = type_info(__TLAS__) }), tlasSSAId, addressSSAId);
   return tlasSSAId;
}

// the overloads of a function have different parameter counts
GetHitObjectIntrinsic :: (name: string, parameterCount: int) -> *HitObjectIntrinsic {
   for * HIT_OBJECT_INTRINSICS {
      if (it.name != name) continue;
      parameters := it.signature;
      returnIndex := find_index_from_right(parameters, "->");
      if (returnIndex != -1)  parameters.count = returnIndex;
      count := 0;
      for parameters  if (it == #char ":") count += 1;
      if (count == parameterCount) return it;
   }
   return null;
}

// the functions of HIT_OBJECT_INTRINSICS: their operands are the arguments.
// the pointer arguments are the hit object, the ray query, the payload and the attributes. spirv wants the variables themselves for these (not loaded)
GenerateHitObjectIntrinsic :: (data: *CompilationData, op: SpvOp, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, spirvType: **Type_Info) -> SSAId {
   RequireCapability(data, .ShaderInvocationReorderEXT);
   RequireExtension(data, "SPV_EXT_shader_invocation_reorder");

   // spirv only asks for ShaderInvocationReorderEXT, but the positions are only there with the position fetch feature of vulkan (rayTracingPositionFetch)
   if (op == .HitObjectGetIntersectionTriangleVertexPositionsEXT) {
      RequireCapability(data, .RayTracingPositionFetchKHR);
      RequireExtension(data, "SPV_KHR_ray_tracing_position_fetch");
   }

   reorders := op == .ReorderThreadWithHintEXT || op == .ReorderThreadWithHitObjectEXT || op == .HitObjectReorderExecuteShaderEXT || op == .HitObjectTraceReorderExecuteEXT;
   if (reorders) {
      assert(data.shaderType == .Rgen, "% only exists in rgen shaders. loc: %", header.name, GetLocationString(cpc));
   } else {
      assert(data.shaderType == .Rgen || data.shaderType == .Rchit || data.shaderType == .Rmiss, "% only exists in rgen, rchit and rmiss shaders. loc: %", header.name, GetLocationString(cpc));
   }

   arguments := cpc.arguments_sorted;
   procedureType := cast(*Type_Info_Procedure) header.type;

   operands: [..] Any;
   operands.allocator = temp;

   resultSSAId: SSAId;
   if (procedureType.return_types.count > 0) {
      resultType := procedureType.return_types[0];
      spirvType.* = resultType;
      resultSSAId = GetNextSSAId(data);
      array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = resultType }), resultSSAId);
   }

   for arguments {
      parameter := header.arguments[it_index];
      if (parameter.name == TLAS_PARAMETER_NAME) {
         array_add(*operands, ac(GenerateTlasFromAddress(data, it, general, function, currentFunction)));
         continue;
      }

      if (parameter.type.type != .POINTER) {
         argumentSSAId := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = parameter.type });
         array_add(*operands, ac(argumentSSAId));
         continue;
      }

      argumentSpirvType: *Type_Info;
      argumentSSAId := GenerateInstructions(data, it, general, function, currentFunction, spirvType = *argumentSpirvType);
      assert(argumentSpirvType != null && argumentSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(it));
      tip := cast(*TypeInfoPointer) argumentSpirvType;

      if parameter.name == {
         case "payload";
            assert(tip.storageClass == .RayPayloadKHR, "the payload of % is the address of a @% variable. loc: %", header.name, RAY_PAYLOAD_QUALIFIER, GetLocationString(it));
         case "attributes";
            assert(tip.storageClass == .HitObjectAttributeEXT, "the attributes of % is the address of a @% variable. loc: %", header.name, HIT_OBJECT_ATTRIBUTE_QUALIFIER, GetLocationString(it));
         case;
            pointerTo := (cast(*Type_Info_Pointer) parameter.type).pointer_to;
            assert(CompareType(tip.pointerTo, pointerTo), "the % argument of % is the address of a % variable. loc: %", parameter.name, header.name, TypeName(pointerTo), GetLocationString(it));
      }
      array_add(*operands, ac(argumentSSAId));
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, .. operands);
   return resultSSAId;
}

DebugString :: struct {
   ssaId:  SSAId;
   text:   string;
}

IsDebugPrint :: (header: *Code_Procedure_Header) -> bool {
   return header.name == DEBUG_PRINT_FUNCTION_NAME && header.notes.count > 0 && header.notes[0].text == INTRINSIC_NOTE_NAME;
}

// the arguments of DebugPrint after the format. the compiler gives them as one varargs node, each cast to Any. these are what is cast
GetDebugPrintArguments :: (cpc: *Code_Procedure_Call) -> [] *Code_Node {
   result: [..] *Code_Node;
   result.allocator = temp;
   for cpc.arguments_sorted {
      if (it.kind != .MAKE_VARARGS) continue;
      for expression: (cast(*Code_Make_Varargs) it).expressions {
         if (expression.kind == .CAST && expression.type != null && expression.type.type == .ANY) {
            array_add(*result, (cast(*Code_Cast) expression).expression);
         } else {
            array_add(*result, expression);
         }
      }
   }
   return result;
}

//
// DebugPrint(format, ..args) is OpExtInst DebugPrintf (NonSemantic.DebugPrintf), the validation layers print it (debugPrintfEXT).
// the format is written like jai's print and becomes a printf format: % is the next argument, %N the Nth one (the one after it is next), %00 nothing, \% a % sign.
// the specifier of an argument comes from its type (%d %u %f, %ld %lu for 64 bit, %vNf for vectors). bools and small integers are printed as u32 and s32, f64 as f32
//
GenerateDebugPrint :: (data: *CompilationData, cpc: *Code_Procedure_Call, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) {
   formatNode := cpc.arguments_sorted[0];
   if (formatNode.kind == .IDENT && (cast(*Code_Ident) formatNode).resolved_declaration != null && ((cast(*Code_Ident) formatNode).resolved_declaration.flags & .IS_CONSTANT)) {
      formatNode = (cast(*Code_Ident) formatNode).resolved_declaration.expression;
   }
   assert(formatNode != null && formatNode.kind == .LITERAL && (cast(*Code_Literal) formatNode).value_type == .STRING, "the format of % must be a constant string. loc: %", DEBUG_PRINT_FUNCTION_NAME, GetLocationString(cpc));
   format := (cast(*Code_Literal) formatNode)._string;

   // the arguments are generated once, in order. the format can use one more than once
   values: [..] SSAId;
   values.allocator = temp;
   specifiers: [..] string;
   specifiers.allocator = temp;
   for argument: GetDebugPrintArguments(cpc) {
      spirvType: *Type_Info;
      valueSSAId := GenerateInstructions(data, argument, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetNodeType(argument) }, spirvType = *spirvType);
      assert(spirvType != null, "loc: %", GetLocationString(argument));
      printedSSAId, specifier := PrintfValue(data, function, valueSSAId, spirvType, argument);
      array_add(*values, printedSSAId);
      array_add(*specifiers, specifier);
   }

   builder: String_Builder;
   operands: [..] Any;
   operands.allocator = temp;
   cursor := 0;
   implicitIndex := 0;
   while cursor < format.count {
      c := format[cursor];
      if (c == 31) { append(*builder, "%%"); cursor += 1; continue; } // \% in a jai string
      if (c != #char "%") {
         append(*builder, c);
         cursor += 1;
         continue;
      }

      cursor += 1;
      index := implicitIndex;
      if (cursor < format.count && is_digit(format[cursor])) {
         if (format[cursor] == #char "0") {
            cursor += 1;
            if (cursor < format.count && format[cursor] == #char "0") { cursor += 1; continue; } // %00 is nothing
         } else {
            number := 0;
            while (cursor < format.count && is_digit(format[cursor])) {
               number = number * 10 + (format[cursor] - #char "0");
               cursor += 1;
            }
            index = number - 1;
         }
      }

      assert(index < values.count, "the format of % uses argument % but there are % arguments. loc: %", DEBUG_PRINT_FUNCTION_NAME, index + 1, values.count, GetLocationString(cpc));
      append(*builder, specifiers[index]);
      array_add(*operands, ac(values[index]));
      implicitIndex = index + 1;
   }

   if (data.debugPrintfSet == 0) {
      data.debugPrintfSet = GetNextSSAId(data);
      RequireExtension(data, "SPV_KHR_non_semantic_info");
   }

   stringSSAId := GetNextSSAId(data);
   array_add(*data.debugStrings, .{ ssaId = stringSSAId, text = builder_to_string(*builder) });

   DEBUG_PRINTF_INSTRUCTION :: cast(u32) 1; // DebugPrintf, the only instruction of NonSemantic.DebugPrintf
   instructionOperands: [..] Any;
   instructionOperands.allocator = temp;
   array_add(*instructionOperands, GetSSAId(data, .{ type = .Void }), GetNextSSAId(data), data.debugPrintfSet, DEBUG_PRINTF_INSTRUCTION, stringSSAId);
   array_add(*instructionOperands, .. operands);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ExtInst, .. instructionOperands);
}

// the value that is printed and its printf specifier
PrintfValue :: (data: *CompilationData, b: *BuilderType, valueSSAId: SSAId, type_: *Type_Info, node: *Code_Node) -> SSAId, string {
   type := UnwindEnum(type_);

   // an address is printed in hex like jai's print does
   if (type.type == TYPE_INFO_POINTER_TAG) {
      assert((cast(*TypeInfoPointer) type).storageClass == .PhysicalStorageBuffer, "only pointers to buffer memory can be printed. loc: %", GetLocationString(node));
      addressSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ConvertPtrToU, GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) u64 }), addressSSAId, valueSSAId);
      return addressSSAId, "0x%lx";
   }

   info, isNumeric := GetNumericInfo(type);
   assert(isNumeric, "% cant print %, only numbers, vectors, bools, enums and pointers. loc: %", DEBUG_PRINT_FUNCTION_NAME, TypeName(type_), GetLocationString(node));

   // the type the value is printed as
   printedKind := info.kind;
   printedBits := info.bitSize;
   if (info.kind == .Bool)                         { printedKind = .Unsigned; printedBits = 32; }
   if (info.kind == .Float && info.bitSize == 64)  printedBits = 32;
   if (info.kind != .Float && info.bitSize < 32)   printedBits = 32;
   assert(printedBits == 32 || info.components == 1, "% cant print vectors of 64 bit numbers. loc: %", DEBUG_PRINT_FUNCTION_NAME, GetLocationString(node));

   printedType := GetNumericType(printedKind, printedBits, info.components);
   printedSSAId := ConvertValue(data, b, valueSSAId, type, printedType, node);

   letter: string;
   if printedKind == {
      case .Float;    letter = "f";
      case .Signed;   letter = ifx printedBits == 64 then "ld" else "d";
      case .Unsigned; letter = ifx printedBits == 64 then "lu" else "u";
   }

   if (info.components > 1) return printedSSAId, join("%v", tprint("%", info.components), letter);
   return printedSSAId, join("%", letter);
}

GetSubgroupIntrinsic :: (name: string) -> *SubgroupIntrinsic {
   for * SUBGROUP_INTRINSICS  if (it.name == name) return it;
   return null;
}

GenerateSubgroupIntrinsic :: (data: *CompilationData, intrinsic: *SubgroupIntrinsic, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, spirvType: **Type_Info) -> SSAId {
   procedureType := cast(*Type_Info_Procedure) header.type;
   resultType := procedureType.return_types[0];
   spirvType.* = resultType;

   op := intrinsic.op;
   if (op == .Nop) {
      valueType := header.arguments[0].type;
      info, isNumeric := GetNumericInfo(valueType);
      assert(isNumeric, "type: %, loc: %", TypeName(valueType), GetLocationString(cpc));

      if info.kind == {
         case .Float;      op = intrinsic.floatOp;
         case .Signed;     op = intrinsic.signedOp;
         case .Unsigned;   op = intrinsic.unsignedOp;
         case .Bool;       op = intrinsic.boolOp;
      }
      assert(op != .Nop, "% doesnt take %. loc: %", intrinsic.name, TypeName(valueType), GetLocationString(cpc));
   }

   RequireCapability(data, .GroupNonUniform);
   RequireCapability(data, intrinsic.capability);

   operands: [..] Any;
   operands.allocator = temp;
   resultSSAId := GetNextSSAId(data);
   scopeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx SpvScope.Subgroup, bitSize = 32 } });
   array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = resultType }), resultSSAId, scopeSSAId);
   if (intrinsic.operation != NO_GROUP_OPERATION)  array_add(*operands, intrinsic.operation);

   for cpc.arguments_sorted {
      argumentSSAId := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[it_index].type });
      array_add(*operands, ac(argumentSSAId));
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, .. operands);
   return resultSSAId;
}

GetMathIntrinsic :: (name: string) -> *MathIntrinsic {
   for * MATH_INTRINSICS  if (it.name == name) return it;
   return null;
}

GenerateMathIntrinsic :: (data: *CompilationData, intrinsic: *MathIntrinsic, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, spirvType: **Type_Info) -> SSAId {
   procedureType := cast(*Type_Info_Procedure) header.type;
   assert(procedureType.return_types.count == 1);
   resultType := procedureType.return_types[0];
   resultInfo, resultIsNumeric := GetNumericInfo(resultType);

   arguments: [..] SSAId;
   arguments.allocator = temp;
   argumentTypes: [..] *Type_Info;
   argumentTypes.allocator = temp;

   for cpc.arguments_sorted {
      argumentType := header.arguments[it_index].type;
      argumentSSAId := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = argumentType });

      // clamp(v, 0, 1) is clamp(v, .{0, 0, 0}, .{1, 1, 1})
      argumentInfo, argumentIsNumeric := GetNumericInfo(argumentType);
      if (intrinsic.broadcast && resultIsNumeric && argumentIsNumeric && argumentInfo.components == 1 && resultInfo.components > 1) {
         argumentSSAId = Broadcast(data, function, argumentSSAId, resultType);
         argumentType = resultType;
      }

      array_add(*arguments, argumentSSAId);
      array_add(*argumentTypes, argumentType);
   }

   // saturate(x) is clamp(x, 0, 1)
   if (intrinsic.name == "saturate") {
      zero := GetSSAId(data, .{ type = .FloatLiteral, floatLiteral = 0 });
      one := GetSSAId(data, .{ type = .FloatLiteral, floatLiteral = 1 });
      if (resultInfo.components > 1) {
         zero = Broadcast(data, function, zero, resultType);
         one = Broadcast(data, function, one, resultType);
      }
      array_add(*arguments, zero, one);
   }

   resultSSAId := GetNextSSAId(data);
   resultTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = resultType });
   operands: [..] Any;
   operands.allocator = temp;

   if (intrinsic.coreOp != .Nop) {
      op := intrinsic.coreOp;

      // mul is one of three instructions depending on what is multiplied
      if (op == .MatrixTimesMatrix) {
         leftIsMatrix := IsMatrixType(argumentTypes[0]);
         rightIsMatrix := IsMatrixType(argumentTypes[1]);
         if (leftIsMatrix && !rightIsMatrix) op = .MatrixTimesVector;
         if (!leftIsMatrix && rightIsMatrix) op = .VectorTimesMatrix;
      }

      if (op == .DPdx || op == .DPdy || op == .Fwidth) {
         assert(data.shaderType == .Fragment, "% only exists in fragment shaders. loc: %", intrinsic.name, GetLocationString(cpc));
      }

      array_add(*operands, resultTypeSSAId, resultSSAId);
      for arguments  array_add(*operands, ac(it));
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, .. operands);
   } else {
      // the kind of the components decides the instruction. for the ones that return a scalar of vectors (length...) it is the argument
      // matrices are of floats
      kindType := ifx resultIsNumeric then resultType else argumentTypes[0];
      kindInfo, kindIsNumeric := GetNumericInfo(kindType);
      if (!kindIsNumeric && IsMatrixType(kindType)) kindInfo.kind = .Float;

      op: GLSLstd450;
      if kindInfo.kind == {
         case .Float;      op = intrinsic.floatOp;
         case .Signed;     op = intrinsic.signedOp;
         case .Unsigned;   op = intrinsic.unsignedOp;
      }
      assert(op != .Bad, "% doesnt take %. loc: %", intrinsic.name, TypeName(kindType), GetLocationString(cpc));

      array_add(*operands, resultTypeSSAId, resultSSAId, data.glslStd450, op);
      for arguments  array_add(*operands, ac(it));
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ExtInst, .. operands);
   }

   spirvType.* = resultType;
   return resultSSAId;
}

// a vector whose components are the scalar
Broadcast :: (data: *CompilationData, b: *BuilderType, scalarSSAId: SSAId, vectorType: *Type_Info) -> SSAId {
   info := GetNumericInfo(vectorType);

   resultSSAId := GetNextSSAId(data);
   operands: [..] Any;
   operands.allocator = temp;
   array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = vectorType }), resultSSAId);
   for 1..info.components  array_add(*operands, scalarSSAId);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .CompositeConstruct, .. operands);

   return resultSSAId;
}

// the functions of RESOURCE_FUNCTIONS that sample, fetch, read or query an image. the row says the kind of the image and what to do
GenerateTextureFunction :: (data: *CompilationData, textureFunction: *ResourceFunction, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, spirvType: **Type_Info) -> SSAId {
   arguments := cpc.arguments_sorted;
   name := textureFunction.name;
   operation := textureFunction.operation;
   kind := textureFunction.kind;
   resultType := (cast(*Type_Info_Procedure) header.type).return_types[0];
   resultTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = resultType });
   resultSSAId := GetNextSSAId(data);
   spirvType.* = resultType;

   Argument :: (index: int, caller := #scope_caller) -> SSAId #expand {
      data, arguments, header := caller.data, caller.arguments, caller.header;
      return GenerateInstructions(data, arguments[index], caller.general, caller.function, caller.currentFunction, .{ spirvShouldHaveBeenType = header.arguments[index].type });
   }

   // the coordinate of a 2D array is the uv and the layer, in spirv they are one vector
   coordinateCount := ifx kind == .Array then 2 else 1;
   CoordinateWithLayer :: (coordinateSSAId: SSAId, layerSSAId: SSAId, type: *Type_Info, caller := #scope_caller) -> SSAId #expand {
      data := caller.data;
      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(caller.function, *data.isBlockReachable, .CompositeConstruct, GetSSAId(data, .{ type = ._Type, _type = type }), resultSSAId, coordinateSSAId, layerSSAId);
      return resultSSAId;
   }

   isDepth   := operation == .Compare || operation == .CompareLod;
   isStorage := operation == .Read || operation == .StorageSize;
   usesSampler := header.arguments.count > 1 && CompareType(header.arguments[1].type, type_info(__Sampler__));

   if (operation == .Sample || operation == .SampleBias || operation == .Compare) {
      assert(data.shaderType == .Fragment, "% only exists in fragment shaders (the lod is implicit). loc: %", name, GetLocationString(cpc));
   }

   // the type of the image is what it is used as. the sampled type is the type of the components of what is read from it (texturei and texelfetchi read integers).
   sampledType := cast(*Type_Info) f32;
   if (operation == .Sample || operation == .Fetch)  sampledType = GetScalarTypeOrVectorElementType(resultType);

   dimensionality := SpvDim._2D;
   if (kind == ._3D)    dimensionality = ._3D;
   if (kind == .Cube)   dimensionality = .Cube;

   imageType := New(TypeInfoImage);
   imageType.* = .{
      sampledType       = sampledType,
      dimensionality    = dimensionality,
      depth             = xx isDepth,
      arrayed           = xx (kind == .Array),
      ms                = xx (kind == .MS),
      sampled           = ifx isStorage then 2 else 1,
      imageFormat       = .Unknown,
   };

   imageSSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, .{ accessChainBaseArrayElementTypeIfImageHeap = imageType });

   if (usesSampler) {
      samplerSSAId := GenerateInstructions(data, arguments[1], general, function, currentFunction);

      // the operands are generated before the sampled image. spirv requires OpSampledImage to be in the block its result is used in, and an operand can branch (a && b for example)
      operands: [6] SSAId; // the coordinate (and the layer) and the operands after it
      for 2..arguments.count - 1 {
         identifier: Identifier;
         operands[it - 2] = GenerateInstructions(data, arguments[it], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[it].type }, identifierOut = *identifier);

         if (operation == .Gather && header.arguments[it].name == "component") {
            assert(identifier.type == .IntLiteral, "the component of % must be a constant. loc: %", name, GetLocationString(arguments[it]));
         }
      }

      coordinateSSAId := operands[0];
      if (kind == .Array)  coordinateSSAId = CoordinateWithLayer(operands[0], operands[1], cast(*Type_Info) f32x3);
      a := coordinateCount; // the first operand after the coordinate

      sampledImageType := New(TypeInfoSampledImage);
      sampledImageType.image = imageType;
      sampledImageSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SampledImage, GetSSAId(data, .{ type = ._Type, _type = sampledImageType }), sampledImageSSAId, imageSSAId, samplerSSAId);

      if operation == {
         case .Sample;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleImplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId);

         case .SampleLod;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleExplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, SpvImageOperandsMask.LodMask, operands[a]);

         case .SampleBias;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleImplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, SpvImageOperandsMask.BiasMask, operands[a]);

         case .SampleGrad;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleExplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, SpvImageOperandsMask.GradMask, operands[a], operands[a + 1]);

         case .Gather;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageGather, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, operands[a]);

         case .Compare;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleDrefImplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, operands[a]);

         case .CompareLod;
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageSampleDrefExplicitLod, resultTypeSSAId, resultSSAId, sampledImageSSAId, coordinateSSAId, operands[a], SpvImageOperandsMask.LodMask, operands[a + 1]);

         case; assert(false, "unreachable");
      }

      return resultSSAId;
   }

   if operation == {
      case .Fetch;
         coordinateSSAId := Argument(1);
         if (kind == .Array)  coordinateSSAId = CoordinateWithLayer(coordinateSSAId, Argument(2), cast(*Type_Info) s32x3);
         // a multisampled image has no lod, its operand is the index of the sample
         operandMask := ifx kind == .MS then SpvImageOperandsMask.SampleMask else .LodMask;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageFetch, resultTypeSSAId, resultSSAId, imageSSAId, coordinateSSAId, operandMask, Argument(1 + coordinateCount));

      case .Size;
         data.usesImageQuery = true;
         // OpImageQuerySizeLod isnt allowed on multisampled images (they have no mips)
         if (kind == .MS)  WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageQuerySize, resultTypeSSAId, resultSSAId, imageSSAId);
         else              WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageQuerySizeLod, resultTypeSSAId, resultSSAId, imageSSAId, Argument(1));

      case .Levels;
         data.usesImageQuery = true;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageQueryLevels, resultTypeSSAId, resultSSAId, imageSSAId);

      case .Samples;
         data.usesImageQuery = true;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageQuerySamples, resultTypeSSAId, resultSSAId, imageSSAId);

      case .Read;
         data.usesImageReadWithoutFormat = true;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageRead, resultTypeSSAId, resultSSAId, imageSSAId, Argument(1));

      case .StorageSize;
         data.usesImageQuery = true;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ImageQuerySize, resultTypeSSAId, resultSSAId, imageSSAId);

      case; assert(false, "unreachable");
   }

   return resultSSAId;
}

// prolly i need a lock or something when make the compiler run in parallel         - apila, 10/06/26
workspaceToBuildOptions: Table(Workspace, BuildOptions);

// the variables of this module that the backend finds by their name (meshvertices, images, workgroupid...), see RegisterIntrinsicVariable
AssertModuleVariablesFound :: () {
   FindIntrinsicVariables();

   assert(meshVerticesVariableIdentifier.type            != .Invalid);
   assert(meshPrimitivesVariableIdentifier.type          != .Invalid);
   for meshPrimitiveIndicesIdentifiers  assert(it.type != .Invalid, "%", MESH_PRIMITIVE_INDICES[it_index].name);
   assert(imageHeapVariableIdentifier.type               != .Invalid);
   assert(samplerHeapVariableIdentifier.type             != .Invalid);
   assert(meshPipelinePushDataVariableIdentifier.type    != .Invalid);
   assert(rtxPipelinePushDataVariableIdentifier.type     != .Invalid);
   assert(computePipelinePushDataVariableIdentifier.type != .Invalid);
   for builtinVariableIdentifiers  assert(it.type != .Invalid, "%", BUILTIN_VARIABLES[it_index].name);
}

// [] type == struct { count: int, data: *type };
// count is the first member, data is the second.
// the WriteTypeOrVariableOrConstant and DoDotsAndArraySubscripts must agree on this
//       - apila, 23/09/26
ARRAY_VIEW_COUNT_FIELD_INDEX  :: 0;
ARRAY_VIEW_DATA_FIELD_INDEX   :: 1;

meshVerticesVariableIdentifier:           Identifier;
meshPrimitivesVariableIdentifier:         Identifier;
meshPrimitiveIndicesIdentifiers:          [MESH_PRIMITIVE_INDICES.count] Identifier;
imageHeapVariableIdentifier:              Identifier;
samplerHeapVariableIdentifier:            Identifier;
meshPipelinePushDataVariableIdentifier:   Identifier;
rtxPipelinePushDataVariableIdentifier:    Identifier;
computePipelinePushDataVariableIdentifier:  Identifier;
builtinVariableIdentifiers:               [BUILTIN_VARIABLES.count] Identifier;

MODULE_NAME :: #run GetModuleName();

GetFolderName :: (path: string) -> string {
   return path_filename(trim_right(path_strip_filename(path), "/\\"));
}

GetModuleName :: () -> string {
   fileName := path_filename(#file);
   if (fileName == "module.jai") {
      return GetFolderName(#filepath);
   } else {
      return path_strip_extension(fileName);
   }
}


// when i start to compile shaders in parallel, i need to synchronize access to this table      - apila, 23/05/26
entryPoints:                  Table(*Code_Procedure_Header, struct {});
functionDependencyTable:      Table(*Code_Procedure_Header, [..] *Code_Procedure_Header); // list of functions that a function calls
globalConstantDeclarations:   Table(*Code_Declaration, struct {});
userFunctionArguments:        Table(*Code_Declaration, struct {}); // this contains arguments to user defined functions. this doesn't include the arguments to the entry point.     - apila, 09/06/26
structDefinitions:            Table(*Type_Info_Struct, *Code_Struct); // needed for the default values of struct members.

// fixed arrays in Function storage class must not have the ArrayStride decoration, but arrays in buffers (PhysicalStorageBuffer) must have it.
// so like TypeInfoDecorationlessCopyOfStruct, local arrays use a copy of the array type, which is registered here. (key: the copy, value: the array it is a copy of)
// the copy is still a Type_Info_Array so the code that handles arrays doesnt need to know about it, only CompareType and HashType do.
decorationlessArrays:         Table(*Type_Info_Array, *Type_Info_Array);

TASK_SHADER_NOTE_NAME      :: "task";
MESH_SHADER_NOTE_NAME      :: "mesh";
FRAGMENT_SHADER_NOTE_NAME  :: "fragment";
RGEN_SHADER_NOTE_NAME      :: "rgen";
RCHIT_SHADER_NOTE_NAME     :: "rchit";
RMISS_SHADER_NOTE_NAME     :: "rmiss";
RAHIT_SHADER_NOTE_NAME     :: "rahit";
RINT_SHADER_NOTE_NAME      :: "rint";
RCALL_SHADER_NOTE_NAME     :: "rcall";
COMPUTE_SHADER_NOTE_NAME   :: "compute";

AggregateUsedFunctions :: (entryPoint: *Code_Procedure_Header, functionDependencyTable: Table(*Code_Procedure_Header, [..] *Code_Procedure_Header), compiledFunctions: Table(*Code_Procedure_Header, BuilderType)) -> BuilderType {
   EnqueueIfNotSeen :: (item: *Code_Procedure_Header, caller := #scope_caller) #expand {
      contains := table_contains(*caller.seen, item);
      if (contains) return;

      Enqueue(*caller.frontier, item);
      TableAdd(*caller.seen, item, .{});
   }

   result: BuilderType;
   frontier: Queue(*Code_Procedure_Header);
   seen: Table(*Code_Procedure_Header, struct {});

   found, firstLevelDependencies := table_find(*functionDependencyTable, entryPoint);
   assert(found);

   for firstLevelDependencies {
      EnqueueIfNotSeen(it);
   }

   while true {
      isDequeued, dependency := Dequeue(*frontier);
      if (!isDequeued) break;

      dependencySpirv := table_find_pointer(*compiledFunctions, dependency);
      assert(dependencySpirv != null);

      AppendBuffers(*result, dependencySpirv);

      found, dependeciesOfTheDependency := table_find(*functionDependencyTable, dependency);
      assert(found);

      for dependeciesOfTheDependency {
         EnqueueIfNotSeen(it);
      }
   }

   return result;
}

// how_to/250_how_parameters_are_passed.jai
IsSmallArgument :: (type: *Type_Info) -> bool {
   return type.runtime_size <= 8 && type.type != .STRUCT;
}

GetParametersFromNotes :: (notes: [] *Code_Note) -> ShaderType, workgroupSize: [3] u32, maxVertices: u32, maxPrimitives: u32, PrimitiveTopology {
   notesAsString := NewArray(notes.count, string);

   for notes {
      notesAsString[it_index] = it.text;
   }

          a, b, c, d, e := GetParametersFromNotes(notesAsString);
   return a, b, c, d, e;
}

// does validation of notes
GetParametersFromNotes :: (notes: [] string) -> ShaderType, workgroupSize: [3] u32, maxVertices: u32, maxPrimitives: u32, PrimitiveTopology {
   shaderType: ShaderType;
   workgroupSize: [3] u32;
   maxVertices: u32;
   maxPrimitives: u32;
   topology: PrimitiveTopology;

   // shader type
   assert(notes.count >= 1, "no notes on entry point!");
   typeNote := notes[0];
   if typeNote == {
      case TASK_SHADER_NOTE_NAME;      shaderType = .Task;
      case MESH_SHADER_NOTE_NAME;      shaderType = .Mesh;
      case FRAGMENT_SHADER_NOTE_NAME;  shaderType = .Fragment;
      case RGEN_SHADER_NOTE_NAME;      shaderType = .Rgen;
      case RCHIT_SHADER_NOTE_NAME;     shaderType = .Rchit;
      case RMISS_SHADER_NOTE_NAME;     shaderType = .Rmiss;
      case RAHIT_SHADER_NOTE_NAME;     shaderType = .Rahit;
      case RINT_SHADER_NOTE_NAME;      shaderType = .Rint;
      case RCALL_SHADER_NOTE_NAME;     shaderType = .Rcall;
      case COMPUTE_SHADER_NOTE_NAME;   shaderType = .Compute;
      case; assert(false, "not yet implemented! note: %", typeNote);
   }

   if shaderType == {
      // @task @x_y_z
      case .Task; {
         assert(notes.count == 2, "[1] = x_y_z workgroup size");
         workgroupSize = ParseWorkgroupSize(notes[1]);
      }

      case .Mesh; {
         assert(notes.count == 4, "[1] = x_y_z workgroup size, [2] = a_b max vertices and max primitives, [3] = [points, lines, triangles] primitive topology");

         // [1]
         workgroupSize = ParseWorkgroupSize(notes[1]);

         // [2]
         {
            maxVerticesAndPrimitivesNote := notes[2];
            maxVerticesAndPrimitives := split(maxVerticesAndPrimitivesNote, "_");
            assert(maxVerticesAndPrimitives.count == 2, "maxVerticesAndPrimitives: %", maxVerticesAndPrimitives);

            ok: bool;
            maxVerticesS64:, ok = string_to_int(maxVerticesAndPrimitives[0]);
            assert(ok, "maxVerticesAndPrimitives[0]: %", maxVerticesAndPrimitives[0]);

            maxPrimitivesS64:, ok = string_to_int(maxVerticesAndPrimitives[1]);
            assert(ok, "maxVerticesAndPrimitives[1]: %", maxVerticesAndPrimitives[1]);

            maxVertices = xx maxVerticesS64;
            maxPrimitives = xx maxPrimitivesS64;
         }

         // [3]
         {
            primitiveTopology := notes[3];
            PRIMITIVE_TOPOLOGIES := string.["points", "lines", "triangles"];
            found := array_find(PRIMITIVE_TOPOLOGIES, primitiveTopology);
            assert(found, "primitiveTopology: %, valid values: %", primitiveTopology, PRIMITIVE_TOPOLOGIES);

            topology = ToPrimitiveTopology(primitiveTopology);
         }
      }

      case .Fragment; {
         assert(notes.count == 1, "fragment shader must take no additional notes");
      }

      case .Rgen; {
         assert(notes.count == 1, "rgen shader must take no additional notes");
      }

      case .Rchit; {
         assert(notes.count == 1, "rchit shader must take no additional notes");
      }

      case .Rmiss; {
         assert(notes.count == 1, "rmiss shader must take no additional notes");
      }

      case .Rahit; #through;
      case .Rint; #through;
      case .Rcall; {
         assert(notes.count == 1, "% shader must take no additional notes", shaderType);
      }

      // @compute @x_y_z
      case .Compute; {
         assert(notes.count == 2, "[1] = x_y_z workgroup size");
         workgroupSize = ParseWorkgroupSize(notes[1]);
      }

      case; assert(false, "not yet implemented! type: %", shaderType);
   }

   return shaderType, workgroupSize, maxVertices, maxPrimitives, topology;
}


// x_y_z. if you omit y and/or z they are 1
ParseWorkgroupSize :: (note: string) -> [3] u32 {
   workgroupSize: [3] u32 = .[1, 1, 1];

   dimensions := split(note, "_");
   assert(dimensions.count >= 1 && dimensions.count <= 3, "dimensions: %, the workgroup size is x_y_z, y and z can be omitted", dimensions);

   for dimensions {
      value, ok := string_to_int(it);
      assert(ok && value > 0, "it: %, couldnt be parsed to a positive int!", it);

      workgroupSize[it_index] = xx value;
   }

   return workgroupSize;
}

// this function doesnt validate the notes
// task shader:
//    @task @x_y_z
// mesh shader:
//    @mesh @x_y_z @maxV_maxP @topology
// fragment shader:
//    @fragment
IsProcedureShaderEntryPoint :: (header: *Code_Procedure_Header) -> bool {
   if (header.notes.count < 1) return false;

   return header.notes[0].text == TASK_SHADER_NOTE_NAME        ||
          header.notes[0].text == MESH_SHADER_NOTE_NAME        ||
          header.notes[0].text == FRAGMENT_SHADER_NOTE_NAME    ||
          header.notes[0].text == RGEN_SHADER_NOTE_NAME        ||
          header.notes[0].text == RCHIT_SHADER_NOTE_NAME       ||
          header.notes[0].text == RMISS_SHADER_NOTE_NAME       ||
          header.notes[0].text == RAHIT_SHADER_NOTE_NAME       ||
          header.notes[0].text == RINT_SHADER_NOTE_NAME        ||
          header.notes[0].text == RCALL_SHADER_NOTE_NAME       ||
          header.notes[0].text == COMPUTE_SHADER_NOTE_NAME;
}

// samplers cant be inlined in the shader: OpConstantSampler is only for opencl (LiteralSampler needs Kernel).
// the embedded samplers of VK_EXT_descriptor_heap need a binding and a mapping for each pipeline. use a constant index instead: samplers[SAMPLER_LINEAR_REPEAT]

// a lot of bullshit happening because i cant create a type and get a handle to it in the metaprogram

//
// there are two approaches to storage classes:
//    - have qualifiers that decorates the pointer type
//    - do a prepass to infer the storage class of a pointer
//
// first option allows a single pass compiler and perhaps simpler to implement because you force the user to provide the storage class.
// second option hides this stuff and does it implicitly but the user still needs to know about storage classes because a function pointer
// cant point to a physical storage buffer and vice versa.
//
// idk what approach to take. both seems fine to me.
//
// i feel like i think it is better for me to let the user tell me what the storage class is
// since the user has more knowledge about the structs he defines. multi level pointers can be solved with giving
// multiple qualifiers. to make this approach bearable there should be defaults. for example a pointer in a struct is physical storage buffer
// if you want it local then you must decorate it manually. i think this design make sense. both from the perspective of the spirv generator and from the persepctive of
// the user. spirv generator expects the pointer type to include the storage class (which is provided by the qualifiers or defaults). from user perspective it makes it obvious
// what he is doing.
//
// also with the qualifier approach i still can do just a little tiny bit of inferring. if declaration and assignment is a single statement then i can be nice and
// infer it directly from what it is assigned to.
//       - apila, 25/04/26
//

//
// it is prolly a good idea to align the vectors to 16 bytes for simd instructions
// the structs in spirv i generate follows the offsets generated by jai strictly (so that your cpu and gpu code matches)
// by making them also offsetted to 16 bytes on cpu it is guranteed that they match and struct is suitable for simd instructions
// idk much about how hardware does simd stuff but im told that if there are aligned then it works better Clueless surely
//
// make the alignment of f32x4 to be 16, f32x3 to be idk, f32x2 i think 8 is good 16 unnecessary Clueless. need to do research a lil bit
//
// when it comes to determining the alignment of a struct in the metaprogram (you know you cant use alignof) the function VeryBadImplementedAlignOfBecauseIDontKnowHowToUseTheProperOneInAMetaprogramWhereTypeIsNotConstantSecondTake
// works a lil bit but if #align is used it wont work. so maybe im thinking as a bad but whatever solution is that maybe duplicate the #align with @align
// use the same data and in that function i can read from @align. this is a terrible solution.now the user needs to make sure that there is @align and #align
// in his struct and also they should match. all this just because i couldnt figure out how to get the alignment of a non constant type. yikes
// or now i think about it maybe dont even have such implementation since it is not the way. the proper way is that the jai compiler tells me what the alignment is
// otherwise i cant make sure if the alignmnets match. maybe jai compiler does some "optimizations" and sets the alignment in a certain way. for that i have to query
// this data from the jai compiler. as far as i know there is no way to get it given the Type.
//
//          - apila, 27/04/26
//
// jblow said on discord that he will move the alignment field to Type_Info_Struct. so the problem above is no more.
//          - apila, 29/04/26
//
// it is there now, alignof uses Type_Info_Struct.alignment.
//

SSAId :: #type,distinct u32;

BuilderType :: #run -> Type {
   if #complete SPIRV_BUILDER_TYPE == {
      case .Byte; return [..] u32; // list of words. one word is 4 bytes
      case .String; return String_Builder;
   }
}

//
// a pointer in the gpu program.
// i should use this everywhere instead of Type_Info_Pointer
// in a similar way to jai compiler i think i need to keep a table of types that i created (only pointers or types that contain pointers, an array of pointers for example)
// and i should add the type to the table if it doesnt exists already. if i do that then i can just the pointer comparison for any type.
// i dont need to create type infos for other types since jai type suffices i think maybe not for the arrays. or a struct containing a pointer?
// i mean i can just use the type info struct in Preload.jai but i still need to create the type and add it to the table i think
//
// but i dont like this approach. it is gonna complicate things. i am looking for a way to be able to determine the storage class of a pointer type from where it is declared
// but still there is this poblem that what the identifier of the type should be. i can go one way but not the other way. i can determine the spirv type from the jai type and where it is declared
// but i cant determine the ssa id of it. so i think i still need something like this.
//             - apila, 21/04/26
//
TypeInfoPointer :: struct {
   using #as info: Type_Info;
   info.type = TYPE_INFO_POINTER_TAG;
   info.runtime_size = 8;

   pointerTo:     *Type_Info;
   storageClass:  SpvStorageClass;
}

TypeInfoSampledImage :: struct {
   using #as info: Type_Info;
   info.type = TYPE_INFO_SAMPLED_IMAGE_TAG;
   info.runtime_size = 0;

   image: *TypeInfoImage;
}

TypeInfoImage :: struct {
   using #as info: Type_Info;
   info.type = TYPE_INFO_IMAGE_TAG;
   info.runtime_size = 0;  // result of OpConstantSizeOfEXT OpTypeImage
                           // same as VkPhysicalDeviceDescriptorHeapPropertiesEXT.imageDescriptorSize

   sampledType:      *Type_Info;
   dimensionality:   SpvDim;
   depth:            int;
   arrayed:          int;
   ms:               int;
   sampled:          int;
   imageFormat:      SpvImageFormat;
}

// this is different than normal array: [] T.
// it doesnt point to anything. if you use it at the end of a struct it extends the struct
// maybe i should have a keyword for this. something like this:
//    MyStruct :: struct {
//       a: float;
//       b: float;
//       datas: f32x4; @extend
//    }
// now datas becomes a runtime array.
// but i dont think this works because in the shader jai wont allow you to use subscript operator.
// maybe for that reason i think of two solutions:
//    - create a struct to wrap up the runtime array.
//       datas: Extend(f32x4);
//    - declare the extended variable as an array view.
//       datas: [] f32x4; @extend
//
// the second one seems nicer in my opinion.
//       - apila, 03/05/26
TypeInfoRuntimeArray :: struct {
   using #as info: Type_Info;
   info.type = TYPE_INFO_RUNTIME_ARRAY_TAG;
   info.runtime_size = 0; // not known at compile time

   elementType: *Type_Info;
}

// man i hate spirv. if a struct is used in PhysicalStorageBuffer storage class, it must have offset decorations
// if it is used in Function storage class it must not have offset decorations. so you have to create two copies of the same struct.
// this is not the only one. stupid fucking language man. and we have to work with this, no other option, bruh moment.
//       - apila, 07/06/26
TypeInfoDecorationlessCopyOfStruct :: struct {
   using #as info: Type_Info;
   info.type = TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;

   copyOf: *Type_Info_Struct;
}

// extending Type_Info_Tag
TYPE_INFO_POINTER_TAG                        :: 669;
TYPE_INFO_SAMPLED_IMAGE_TAG                  :: 670;
TYPE_INFO_IMAGE_TAG                          :: 671;
TYPE_INFO_RUNTIME_ARRAY_TAG                  :: 672;
TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG  :: 673;

// Identifier is anything that can be given an SSA id
Identifier :: struct {
   type: enum {
      Invalid;
      IntLiteral;
      FloatLiteral;
      Function;
      _Type;
      Void;
      Variable;
      CompositeLiteral;
      BoolLiteral;
      ConstantSizeOf;
      NullConstant;   // OpConstantNull. zero value of nullConstant type.
      Float64Literal;
   };

   using value: union {
      // store Type_Info_Integer + value instead?
      //    - apila, 06/05/26
      intLiteral:                   struct {
                                       unsigned:   bool;
                                       value:      union {
                                                      _s64: s64;
                                                      _u64: u64;
                                                   };
                                       bitSize:    int;
                                    };
      floatLiteral:                 float;
      function:                     *Code_Procedure_Header;
      _type:                        *Type_Info;
      // _void: // Void doesnt have a value
      variable:                     struct {
                                       declaration: *Code_Declaration;
                                    };
      compositeLiteral:             struct {
                                       type:       *Type_Info;
                                       arguments:  [] *Identifier;
                                    };
      boolLiteral:                  bool;
      constantSizeOf:               *Type_Info;
      nullConstant:                 *Type_Info;
      float64Literal:               float64;
   };
}

HashType :: (type_: *Type_Info) -> u32 {
   // must agree with CompareType: types that are equal must have the same hash.
   // CompareType unwinds the variants that are not distinct and compares an enum as its integer type.
   type := UnwindEnum(UnwindVariantsUpToDistinct(type_));

   // the notes on the struct members are enough and an array of pointers is an array of TypeInfoPointer (see ConvertJaiTypeIfNecessary),
   // so the only thing that remains is TypeInfoPointer. so i dont need to check if a type contains pointer.
   // because thats the only type i create. i also create fixed arrays so i think they need to be handled seperately too :(. if only there was a way to create types
   // and get a handle to them in a metaprogram :(.
   if (type.type == TYPE_INFO_POINTER_TAG) {
      tip := cast(*TypeInfoPointer) type;

      hash: u32 = 17;
      hash = hash * 31 + HashType(tip.pointerTo);
      hash = hash * 31 + get_hash(tip.storageClass);

      return hash;
   }

   if (type.type == TYPE_INFO_SAMPLED_IMAGE_TAG) {
      tisi := cast(*TypeInfoSampledImage) type;
      return HashType(tisi.image);
   }

   if (type.type == TYPE_INFO_IMAGE_TAG) {
      tim := cast(*TypeInfoImage) type;

      hash: u32 = 17;
      hash = hash * 31 + HashType(tim.sampledType);
      hash = hash * 31 + get_hash(tim.dimensionality);
      hash = hash * 31 + get_hash(tim.depth);
      hash = hash * 31 + get_hash(tim.arrayed);
      hash = hash * 31 + get_hash(tim.ms);
      hash = hash * 31 + get_hash(tim.sampled);
      hash = hash * 31 + get_hash(tim.imageFormat);

      return hash;
   }

   if (type.type == TYPE_INFO_RUNTIME_ARRAY_TAG) {
      tira := cast(*TypeInfoRuntimeArray) type;
      return HashType(tira.elementType);
   }

   // must agree with CompareType which compares the arguments and the returns. (the spirv types of functions are created for each function, see GetFunctionSpirvType)
   if (type.type == .PROCEDURE) {
      tip := cast(*Type_Info_Procedure) type;

      hash: u32 = 23;
      for tip.argument_types  hash = hash * 31 + HashType(it);
      for tip.return_types    hash = hash * 37 + HashType(it);

      return hash;
   }

   // must agree with CompareType which compares the struct it is a copy of. (every declaration creates its own TypeInfoDecorationlessCopyOfStruct)
   if (type.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) {
      tidcos := cast(*TypeInfoDecorationlessCopyOfStruct) type;
      return HashType(tidcos.copyOf) * 31 + TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
   }

   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;

      if (tia.array_type == .FIXED) {
         hash: u32 = 17;
         hash = hash * 31 + HashType(tia.element_type);
         hash = hash * 31 + get_hash(tia.array_count);
         hash = hash * 31 + cast(u32) IsDecorationlessArray(tia);

         return hash;
      }

      // must agree with CompareType which compares the element types
      if (tia.array_type == .VIEW) {
         hash: u32 = 19;
         hash = hash * 31 + HashType(tia.element_type);
         hash = hash * 31 + cast(u32) IsDecorationlessArray(tia);

         return hash;
      }
   }

   //
   // the jai types cant be hashed by their pointers. the same type has different Type_Infos in different workspaces
   // (u32 of the metaprogram is not the u32 of the shaders), CompareType compares what they are.
   //
   hash: u32 = 29;
   hash = hash * 31 + cast,no_check(u32) type.type;
   hash = hash * 31 + cast,no_check(u32) type.runtime_size;

   if type.type == {
      case .INTEGER;
         hash = hash * 31 + cast(u32) (cast(*Type_Info_Integer) type).signed;

      // compared by their names
      case .STRUCT;
         hash = hash * 31 + get_hash((cast(*Type_Info_Struct) type).name);
      case .VARIANT;
         hash = hash * 31 + get_hash((cast(*Type_Info_Variant) type).name);
   }

   return hash;
}

// cant do "==" anymore even if the types are jai types because they come from different workspaces.
CompareType :: (a_: *Type_Info, b_: *Type_Info) -> bool {
   a := UnwindEnum(UnwindVariantsUpToDistinct(a_));
   b := UnwindEnum(UnwindVariantsUpToDistinct(b_));

   if (a.type != b.type || a.runtime_size != b.runtime_size) return false;

   type := a.type;

   if type == {
      case .INTEGER;
         tiiA := cast(*Type_Info_Integer) a;
         tiiB := cast(*Type_Info_Integer) b;

         return tiiA.signed == tiiB.signed;

      case .FLOAT;
         return true;

      case .BOOL;
         return true;

      case .STRING;
         assert(false, "idk about this since this also contains a pointer");
         return false;

      case .POINTER;
         assert(false);
         return false;

      case TYPE_INFO_POINTER_TAG;
         tipA := cast(*TypeInfoPointer) a;
         tipB := cast(*TypeInfoPointer) b;

         return tipA.storageClass == tipB.storageClass && CompareType(tipA.pointerTo, tipB.pointerTo);

      case TYPE_INFO_IMAGE_TAG;
         timA := cast(*TypeInfoImage) a;
         timB := cast(*TypeInfoImage) b;

         return   CompareType(timA.sampledType, timB.sampledType) &&
                  timA.dimensionality  == timB.dimensionality     &&
                  timA.depth           == timB.depth              &&
                  timA.arrayed         == timB.arrayed            &&
                  timA.ms              == timB.ms                 &&
                  timA.sampled         == timB.sampled            &&
                  timA.imageFormat     == timB.imageFormat;

      case TYPE_INFO_RUNTIME_ARRAY_TAG;
         tiraA := cast(*TypeInfoRuntimeArray) a;
         tiraB := cast(*TypeInfoRuntimeArray) b;

         return CompareType(tiraA.elementType, tiraB.elementType);

      case TYPE_INFO_SAMPLED_IMAGE_TAG;
         tisiA := cast(*TypeInfoSampledImage) a;
         tisiB := cast(*TypeInfoSampledImage) b;

         return CompareType(tisiA.image, tisiB.image);

      case .PROCEDURE;
         tipA := cast(*Type_Info_Procedure) a;
         tipB := cast(*Type_Info_Procedure) b;

         if (tipA.argument_types.count != tipB.argument_types.count) return false;
         if (tipA.return_types.count != tipB.return_types.count) return false;

         for tipA.argument_types {
            if (!CompareType(it, tipB.argument_types[it_index])) return false;
         }

         for tipA.return_types {
            if (!CompareType(it, tipB.return_types[it_index])) return false;
         }

         return true;

      case .VOID;
         return true;

      case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
         tidcosA := cast(*TypeInfoDecorationlessCopyOfStruct) a;
         tidcosB := cast(*TypeInfoDecorationlessCopyOfStruct) b;
         return CompareType(tidcosA.copyOf, tidcosB.copyOf);

      // this implementation is kaputt. but it works a little bit
      case .STRUCT;
         // actually the notes on the types also determine the type of struct
         // if you need structs with different storage class pointers then you need to create a new struct.
         tisA := cast(*Type_Info_Struct) a;
         tisB := cast(*Type_Info_Struct) b;
         if (tisA.name != tisB.name) return false;

         // anonymous structs and unions all have the same name (it is empty), and so can types in different scopes
         return CompareStructMembers(tisA, tisB);

      case .ARRAY;
         tiaA := cast(*Type_Info_Array) a;
         tiaB := cast(*Type_Info_Array) b;

         if (tiaA.array_type != tiaB.array_type) return false;

         arrayType := tiaA.array_type;
         assert(arrayType != .RESIZABLE);

         if arrayType == {
            case .FIXED;
               if (IsDecorationlessArray(tiaA) != IsDecorationlessArray(tiaB)) return false;
               return tiaA.array_count == tiaB.array_count && CompareType(tiaA.element_type, tiaB.element_type);
            case .VIEW;
               if (IsDecorationlessArray(tiaA) != IsDecorationlessArray(tiaB)) return false;
               return CompareType(tiaA.element_type, tiaB.element_type);
            case; assert(false); return false;
         }

      case .VARIANT;
         // this implementation kaputt but it works. a little bit
         tivA := cast(*Type_Info_Variant) a;
         tivB := cast(*Type_Info_Variant) b;

         unwindedA := UnwindVariantsUpToDistinct(tivA);
         unwindedB := UnwindVariantsUpToDistinct(tivB);

         stillBothVariant := unwindedA.type == .VARIANT && unwindedB.type == .VARIANT;
         if (stillBothVariant) {
            variantA := cast(*Type_Info_Variant) unwindedA;
            variantB := cast(*Type_Info_Variant) unwindedB;

            return variantA.name == variantB.name;
         }

         return CompareType(unwindedA, unwindedB);

      case; assert(false, "type: %", type); return false;
   }
}


// the structs have the same name. what the members point to is only compared by name, a struct can point to itself
CompareStructMembers :: (a: *Type_Info_Struct, b: *Type_Info_Struct) -> bool {
   if (a == b) return true;
   if (a.members.count != b.members.count) return false;
   if ((a.textual_flags & .UNION) != (b.textual_flags & .UNION)) return false;

   for a.members {
      other := b.members[it_index];
      if (it.name != other.name || it.offset_in_bytes != other.offset_in_bytes) return false;
      if (!CompareMemberType(it.type, other.type)) return false;
   }

   return true;
}

CompareMemberType :: (a_: *Type_Info, b_: *Type_Info, isPointee := false) -> bool {
   a := UnwindEnum(UnwindVariantsUpToDistinct(a_));
   b := UnwindEnum(UnwindVariantsUpToDistinct(b_));
   if (a == b) return true;
   if (a.type != b.type || a.runtime_size != b.runtime_size) return false;

   if a.type == {
      case .INTEGER;
         return (cast(*Type_Info_Integer) a).signed == (cast(*Type_Info_Integer) b).signed;

      case .VARIANT;
         return (cast(*Type_Info_Variant) a).name == (cast(*Type_Info_Variant) b).name;

      case .STRUCT;
         tisA := cast(*Type_Info_Struct) a;
         tisB := cast(*Type_Info_Struct) b;
         return tisA.name == tisB.name && (isPointee || CompareStructMembers(tisA, tisB));

      case .ARRAY;
         tiaA := cast(*Type_Info_Array) a;
         tiaB := cast(*Type_Info_Array) b;
         if (tiaA.array_type != tiaB.array_type || tiaA.array_count != tiaB.array_count) return false;
         return CompareMemberType(tiaA.element_type, tiaB.element_type, isPointee || tiaA.array_type != .FIXED);

      case .POINTER;
         return CompareMemberType((cast(*Type_Info_Pointer) a).pointer_to, (cast(*Type_Info_Pointer) b).pointer_to, isPointee = true);
   }

   return true;
}

// == must be defined on T
ArrayEquals :: (a: [] $T, b: [] T) -> bool {
   if a.count != b.count return false;
   for a {
      if it != b[it_index] return false;
   }
   return true;
}

IdentifierHash :: (using identifier: Identifier) -> u32 {
   if #complete type == {
      case .Invalid; assert(false); return 69;
      case .IntLiteral;
         if (intLiteral.unsigned) {
            return get_hash(intLiteral.value._u64);
         } else {
            return get_hash(intLiteral.value._s64);
         }

      case .FloatLiteral; return get_hash((cast(*u32) *floatLiteral).*);
      case .Float64Literal; return get_hash((cast(*u64) *float64Literal).*) * 31 + 64;
      case .Function; return get_hash(function);
      case ._Type; return HashType(_type);
      case .Void; return 69; // does the hash matter here?
      case .Variable;
            return get_hash(variable.declaration);
      case .CompositeLiteral;
         hash: u32 = 17;
         hash = hash * 31 + get_hash(compositeLiteral.type);

         for compositeLiteral.arguments {
            hash = hash * 31 + IdentifierHash(it.*);
         }

         return hash;
      case .BoolLiteral; return get_hash(boolLiteral);
      case .ConstantSizeOf; return HashType(constantSizeOf);
      case .NullConstant; return HashType(nullConstant) * 31 + 7;
   }

   assert(false, "type: %", type);
}

IdentifierCompare :: (a: Identifier, b: Identifier) -> bool {
   if (a.type != b.type) return false;

   type := a.type;
   if #complete type == {
      case .Invalid; assert(false); return false;
      case .IntLiteral;
         if (a.intLiteral.bitSize != b.intLiteral.bitSize) return false;
         if (a.intLiteral.unsigned != b.intLiteral.unsigned) return false;

         unsigned := a.intLiteral.unsigned; // or b.intLiteral.unsigned they have the same value at this point
         if (unsigned) {
            if (a.intLiteral.value._u64 != b.intLiteral.value._u64) return false;
         } else {
            if (a.intLiteral.value._s64 != b.intLiteral.value._s64) return false;
         }

         return true;
      // by their bits, like IdentifierHash. (0.0 == -0.0 but they are different constants, and NaN != NaN)
      case .FloatLiteral; return (cast(*u32) *a.floatLiteral).* == (cast(*u32) *b.floatLiteral).*;
      case .Float64Literal; return (cast(*u64) *a.float64Literal).* == (cast(*u64) *b.float64Literal).*;
      case .Function; return a.function == b.function; // if they point to the same code node
      case ._Type;
         return CompareType(a._type, b._type);

      case .Void; return true;
      case .Variable;
         return a.variable.declaration == b.variable.declaration; // two variables are equal if they have the same declaration
      case .CompositeLiteral;
         if (a.compositeLiteral.type != b.compositeLiteral.type) return false;
         if (a.compositeLiteral.arguments.count != b.compositeLiteral.arguments.count) return false;

         argumentCount := a.compositeLiteral.arguments.count; // or b.compositeLiteral.arguments.count, they are equal at this point
         for 0..argumentCount - 1 {
            identifierA := a.compositeLiteral.arguments[it].*;
            identifierB := b.compositeLiteral.arguments[it].*;

            if(!IdentifierCompare(identifierA, identifierB)) return false;
         }

         return true;
      case .BoolLiteral;
         return a.boolLiteral == b.boolLiteral;

      case .ConstantSizeOf;
         //
         // it is not explicitly stated in the spirv docs but implicitly there, is that,
         // the size of an OpTypeImage is same no matter what the parameters are.
         // here size means the value returned by OpConstantSizeOfEXT.
         // this corresponds to VkPhysicalDeviceDescriptorHeapPropertiesEXT.imageDescriptorSize in vulkan.
         //       - apila, 03/05/26
         //

         // could have done it so that for all the image types i return true.
         // probably better. idk.
         return CompareType(a.constantSizeOf, b.constantSizeOf);
      case .NullConstant; return CompareType(a.nullConstant, b.nullConstant);
   }

   assert(false, "type: %", type);
}

// now unused but could be of use if i change how i store types. maybe possibly Clueless
DoesTypeContainPointer :: (type: *Type_Info) -> bool {
   if type.type == {
      case .INTEGER;
         return false;
      case .FLOAT;
         return false;
      case .BOOL;
         return false;
      case .STRING;
         return true;
      case .POINTER;
         return true;

      case TYPE_INFO_POINTER_TAG;
         return true;

      case TYPE_INFO_IMAGE_TAG;
         return false;

      case TYPE_INFO_RUNTIME_ARRAY_TAG;
         return false;

      case TYPE_INFO_SAMPLED_IMAGE_TAG;
         return false;

      case .PROCEDURE;
         tip := cast(*Type_Info_Procedure) type;

         for tip.return_types {
            if (DoesTypeContainPointer(it)) {
               return true;
            }
         }

         for tip.argument_types {
            if (DoesTypeContainPointer(it)) {
               return true;
            }
         }

         return false;

      case .VOID;
         return false;
      case .STRUCT;
         tis := cast(*Type_Info_Struct) type;
         for GetStructMembers(tis) {
            if (DoesTypeContainPointer(it.type)) {
               return true;
            }
         }

         return false;

      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         assert(tia.array_type == .FIXED, "tia.array_type: %", tia.array_type);

         return DoesTypeContainPointer(tia.element_type);
      case .OVERLOAD_SET;
         assert(false, "OVERLOAD_SET");
      case .ANY;
         assert(false, "ANY");
      case .ENUM;
         return false;
      case .POLYMORPHIC_VARIABLE;
         assert(false, "POLYMORPHIC_VARIABLE");
      case .TYPE;
         assert(false, "TYPE");
      case .CODE;
         assert(false, "CODE");
      case .SCOPE;
         assert(false, "SCOPE");
      case .UNTYPED_LITERAL;
         assert(false, "UNTYPED_LITERAL");
      case .UNTYPED_ENUM;
         assert(false, "UNTYPED_ENUM");
      case .VARIANT;
         assert(false, "VARIANT");
   }

   assert(false);
   return false;
}

IdentifierWriteStatus :: enum {
   BeingProcessed;
   Written;
}

// data for compiling one single entry point (single spirv module).
CompilationData :: struct {
   workgroupSize:                            [3] u32;
   maxVertices:                              int;
   maxPrimitives:                            int;
   primitiveTopology:                        PrimitiveTopology;
   identifierToSSAId:                        Table(Identifier, SSAId, IdentifierHash, IdentifierCompare);
   ssaIota:                                  SSAId;

   locationsConsumedByPerVertexUserStruct:   int;
   meshVertexOutVariableIdentifier:          Identifier;
   meshPrimitiveOutVariableIdentifier:       Identifier;
   writtenIdentifiers:                       Table(Identifier, IdentifierWriteStatus, IdentifierHash, IdentifierCompare);
   pendingPointers:                          [..] Identifier; // forward declared pointer types whose OpTypePointer is written once their pointee is written. see DeclareRecursivePointers
   recursivePointersVisited:                 VisitedTypes;    // see DeclareRecursivePointers
   shaderDataPointerVariableIdentifier:      Identifier;
   codeNodeTypes:                            Table(*Code_Node, *Type_Info);
   forLoopNodes:                             Table(*Code_For, ForLoopNodes); // nodes created by the backend for for loops. see GetForLoopNodes
   fragmentVertexInVariableIdentifier:       Identifier;
   fragmentPrimitiveInVariableIdentifier:    Identifier;
   fragmentOutputIdentifiers:                [] Identifier;
   shaderType:                               ShaderType;
   entryFunction:                            *Code_Procedure_Header;
   extraTypeDependencies:                    Table(Identifier, [..] Identifier, IdentifierHash, IdentifierCompare);
   loopStack:                                [..] *LoopData; // the loops we are in, the innermost last
   generalBuilder:                           *BuilderType;   // the "general" builder of the function being generated, where its OpVariables go. for code that doesnt have it at hand (access chains)
   multipleReturnValues:                     Table(*Code_Procedure_Call, SSAId); // the struct returned by a call of a procedure with more than one return value
   proceduresBeingTyped:                     [..] *Code_Procedure_Header; // see the .PROCEDURE_HEADER case of DetermineCodeNodeTypes
   untypecheckedProcedure:                   *Code_Procedure_Header; // the first procedure the shader calls whose body jai hasnt typechecked, see DetermineProcedureHeaderType
   usingVariables:                           Table(*Code_Using, [..] *Code_Declaration); // see EvaluateUsingBaseOnce
   usingStack:                               [..] UsingInScope; // the using statements in scope while typing, the innermost last. see GetUsingAccess
   usingAccesses:                            Table(*Code_Ident, *Code_Binary_Operator); // an identifier that is a member reached through using is generated as this access (base.member)
   pointerIterators:                         Table(*Code_Declaration, *Code_For); // the it of a for * loop. it is the address of the element, see the .FOR case of DetermineCodeNodeTypes
   pointerValues:                            Table(*Code_Declaration, PointerValue); // variables that are a pointer that is not stored anywhere, see PointerValue
   loopBases:                                Table(*Code_Declaration, LoopBase); // see LoopBase
   implicitThenValues:                       Table(*Code_Node, ImplicitThenValue); // see GetImplicitThen
   unionAddresses:                           [..] UnionAddress; // see UnionAddress
   vectorParts:                              [..] VectorPart;   // see VectorPart
   matrixPointersWithLayout:                 Table(SSAId, bool); // see GetPointerWithMatrixLayout
   arrayParameters:                          Table(*Code_Declaration, *Code_Declaration); // a [] parameter of a procedure or a macro that is given an array that cant be viewed (a mesh output, a workgroup or local array) is that array, see BindArrayArguments
   pointerParameters:                        Table(*Code_Declaration, *TypeInfoPointer); // a pointer parameter of a procedure that is given a pointer to a local, workgroup... variable, see BindPointerArguments
   interfaceVariableIdentifiers:             [..] Identifier; // other global variables the entry point uses (workgroup variables)
   usesInt64Atomics:                         bool;
   usesDemote:                               bool;
   usesImageQuery:                           bool;
   usesImageReadWithoutFormat:               bool;
   debugPrintfSet:                           SSAId; // NonSemantic.DebugPrintf, 0 if the shader doesnt print. see GenerateDebugPrint
   debugStrings:                             [..] DebugString; // the format strings of DebugPrint (OpString)
   hitAttributeDeclared:                     bool; // there is at most one hit attribute and one incoming callable data variable, see DeclareNotedVariable
   incomingCallableDataDeclared:             bool;
   taskPayloadVariableIdentifier:            Identifier; // there is at most one, see DeclareNotedVariable
   endsInvocation:                           bool; // the shader has a reachable EmitMeshTasks, IgnoreIntersection or TerminateRay
   invocationEndingFunctions:                [..] *Code_Procedure_Header; // the functions that have one of them, see NoteInvocationEnd
   callsWithPendingDefers:                   [..] CallWithPendingDefer;   // see AssertCallsCantSkipDefers
   capabilities:                             [..] SpvCapability; // the capabilities of the instructions and builtins that are used (besides the ones of the shader type and the uses above), see RequireCapability
   extensions:                               [..] string;        // see RequireExtension
   pendingExitVariableSSAId:                 SSAId;          // see GenerateLoopExit. 0 if the function doesnt have it yet
   isBlockReachable:                         bool = true;   // this is a flag that keep tracks if a block terminating instruction has been seen in the block we are compiling.
                                                            // this flag is reset every time we start a new block.
                                                            // if you want to parallelize the compiler then you should store this per thread in a tls (thats easy with ApilaDispatch).
                                                            //    - apila, 09/05/26
   glslStd450:                               SSAId;
   macroExpansionCalls:                      [..] *Code_Procedure_Call;
   macroReturns:                             [..] MacroReturnData; // for macros that return from somewhere other than their last statement. see the macro case of .PROCEDURE_CALL
   returnDepths:                             [..] int; // what a return in the code being generated returns from, see GetReturnDepth
   forExpansionCalls:                        [..] *Code_Procedure_Call; // the calls of for_expansion we are in, see GetInsertReturnDepth
   aliasedPointerDeclarations:               [..] SSAId; // the variables and parameters that hold buffer pointers, see NoteBufferPointerDeclaration
   aliasedDeclarations:                      [..] SSAId; // the parameters that are buffer pointers
   rayPayloadVariableIdentifiers:            [..] Identifier;
   incomingRayPayloadVariableIdentifier:     Identifier;
   deferStack:                               [..] *Code_Defer;  // defers of the scopes we are in, the innermost last. see the .DEFER case of GenerateInstructions
   macroDeferBases:                          [..] int;          // for each macro expansion we are in, the count of deferStack when the expansion started
   declaredVariables:                        Table(*Code_Declaration, struct {}); // variables whose OpVariable is written. a deferred block is generated at every exit of its scope, its variables are declared once.

   HashStringArray :: (x: [] string) -> u32 {
      #import "Hash";
      return get_hash(x);
   }

   CompareStringArray :: (a: [] string, b: [] string) -> bool {
      if a.count != b.count return false;
      for a {
         if it != b[it_index] return false;
      }

      return true;
   }
}

LoopData :: struct {
   headerLabelSSAId:       SSAId;
   conditionLabelSSAId:    SSAId;
   bodyLabelSSAId:         SSAId;
   continueLabelSSAId:     SSAId;
   mergeLabelSSAId:        SSAId;
   deferBase:              int;   // count of CompilationData.deferStack when the body of the loop started. break and continue run the defers above it
   iteratorDeclaration:    *Code_Declaration; // break it; and continue it; refer to a for loop by its iterator, break x; to a while x := ... by its variable
   isMacro:                bool;  // the loop a macro with an early return is put in. it is not a loop for break and continue
   crossingExitCodes:      [..] s32; // the exits from inside this loop to a loop outside of it, see GenerateLoopExit
}

// local size is provided via notes like so: @x_y_z
// if you omit y and/or z (or even x) they default to 1
//
// the function must be provided using code_of otherwise jai doesnt compile the body of the function
// and body_or_null is always null even if i wait in a loop until it is not null anymore
// returns the procedure whose body is not typechecked if there is one (the entry point or a procedure it calls), the spirv is empty then
CompileToSpirv :: (header: *Code_Procedure_Header, type: ShaderType, workgroupSize: [3] u32 = .[1, 1, 1], maxVertices: u32 = 0, maxPrimitives: u32 = 0, primitiveTopology: PrimitiveTopology = .Triangles) -> [] u8, untypechecked: *Code_Procedure_Header {
   // parameter validation
   if (type == .Mesh) {
      assert(maxVertices > 0, "max vertices must be greater than zero.");
      assert(maxPrimitives > 0, "max primitives must be greater than zero.");
   }

   body := header.body_or_null;
   if (body == null) return .[], header;
   block := body.block;
   functionName := header.name;

   data: CompilationData;
   data.shaderType = type;
   data.entryFunction = header;
   data.workgroupSize = workgroupSize;
   data.maxVertices = maxVertices;
   data.maxPrimitives = maxPrimitives;
   data.primitiveTopology = primitiveTopology;
   data.glslStd450 = GetNextSSAId(*data);

   // arguments
   if type == {
      // data: *TaskData
      case .Task; {
         assert(header.arguments.count == 1, "a task shader takes one argument: data: *TaskData");
         assert(header.arguments[0].type.type == .POINTER, "the argument of a task shader must be a pointer");
         data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[0] };
      }

      case .Mesh; {
         index := 0;

         // first argument: [] MeshOutVertex. MeshOutVertex is user defined struct
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .ARRAY, "first argument wrong");
            array := cast(*Type_Info_Array) header.arguments[index].type;

            data.meshVertexOutVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
            data.locationsConsumedByPerVertexUserStruct = CalculateLocationsConsumed(array.element_type);
         }

         // second argument: mOutPrimitive: *[] MeshOutPrimitive. MeshOutPrimitive is user defined struct
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .ARRAY, "second argument wrong");
            array := cast(*Type_Info_Array) header.arguments[index].type;

            data.meshPrimitiveOutVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }

         // third argument: *MeshData. MeshData is user defined struct
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enoufh arguments");
            assert(header.arguments[index].type.type == .POINTER, "third argument wrong");
            pointer := cast(*Type_Info_Pointer) header.arguments[index].type;

            data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }
      }

      case .Fragment;
         index := 0;

         // first argument: mOutVertex: MeshOutVertex
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .STRUCT, "first argument wrong");
            tis := cast(*Type_Info_Struct) header.arguments[index].type;

            data.fragmentVertexInVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
            data.locationsConsumedByPerVertexUserStruct = CalculateLocationsConsumed(tis);
         }

         // second argument: mOutPrimitive: MeshOutPrimitive
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .STRUCT, "second argumnet wrong");
            tis := cast(*Type_Info_Struct) header.arguments[index];

            data.fragmentPrimitiveInVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }

         // third argument: data: *FragmentData
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .POINTER, "third argument wrong");
            tip := cast(*Type_Info_Pointer) header.arguments[index].type;

            data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }

      case .Rgen; {
         index := 0;

         // first argument: data: *RgenData
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .POINTER, "first argument wrong");
            tip := cast(*Type_Info_Pointer) header.arguments[index].type;
            data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }
      }

      case .Rchit; {
         index := 0;

         // first argument: data: *RchitData
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .POINTER, "first argument wrong");
            tip := cast(*Type_Info_Pointer) header.arguments[index].type;
            data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }
      }

      case .Rahit; #through;
      case .Rint; #through;
      case .Rcall; #through;
      case .Rmiss; {
         index := 0;

         // first argument: data: *RmissData
         {
            defer index += 1;

            assert(header.arguments.count > index, "not enough arguments");
            assert(header.arguments[index].type.type == .POINTER, "first argument wrong");
            tip := cast(*Type_Info_Pointer) header.arguments[index].type;
            data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[index] };
         }
      }

      // data: *ComputeData
      case .Compute; {
         assert(header.arguments.count == 1, "a compute shader takes one argument: data: *ComputeData");
         assert(header.arguments[0].type.type == .POINTER, "the argument of a compute shader must be a pointer");
         data.shaderDataPointerVariableIdentifier = .{ type = .Variable, variable.declaration = header.arguments[0] };
      }

      case; assert(false, "not implemented yet. type: %", type);
   }

   // returns
   if type == {
      case .Task; assert(header.returns.count == 0, "task shader must return nothing");
      case .Mesh; assert(header.returns.count == 0, "mesh shader must return nothing");
      case .Fragment;
         data.fragmentOutputIdentifiers = NewArray(header.returns.count, Identifier);
         for header.returns {
            _, isNumeric := GetNumericInfo(it.type);
            assert(isNumeric || IsMatrixType(it.type), "returning stuff other than intrinsics not implemented yet! you tried to return: %", TypeName(it.type));
            assert(!IsBoolOrBoolVector(it.type), "a fragment shader cant output a bool. loc: %", GetLocationString(it));

            data.fragmentOutputIdentifiers[it_index] = .{ type = .Variable, variable.declaration = it };
         }

      case .Rgen; {
         assert(header.returns.count == 0, "rgen shader must return nothing");
      }

      case .Rchit; {
         assert(header.returns.count == 0, "rchit shader must return nothing");
      }

      case .Rmiss; #through;
      case .Rahit; #through;
      case .Rint; #through;
      case .Rcall; {
         assert(header.returns.count == 0, "% shader must return nothing", type);
      }

      case .Compute; {
         assert(header.returns.count == 0, "compute shader must return nothing");
      }

      case; assert(false, "not implemented yet. type: %", type);
   }

   DetermineCodeNodeTypes(*data, body.block);
   if (data.untypecheckedProcedure != null) return .[], data.untypecheckedProcedure;

   functionsBuilder: BuilderType;
   GenerateFunctions(*data, body, *functionsBuilder);

   assert(type != .Task || data.endsInvocation, "task shader % never calls %. it is undefined behaviour if an invocation ends without it", functionName, EMIT_MESH_TASKS_NAME);
   AssertCallsCantSkipDefers(*data);

   b: BuilderType;
   #if SPIRV_BUILDER_TYPE == .Byte {
      MAGIC_NUMBER: u32 : 0x07230203;
      array_add(*b, MAGIC_NUMBER);
      array_add(*b, (1 << 16) | (6 << 8)); // version 1.6
      array_add(*b, xx SpvSourceLanguage.ApilaJai);

      //
      // there are two approaches to determining the ssa id bound:
      //    - dont write now. write it after you are done generating everything
      //    - after you traverse the syntax tree before calling WriteTypeOrVariableOrConstant
      //       call another function that generates ssa ids for all dependencies recursively, so that way you make sure all the ssa ids are generated
      //
      // this problem arises becuase i lazily discover the dependencies of types in the WriteTypeOrVariableOrConstant function during i output stuff
      // i think the second approach is the proper one because you are sure ids are stabilized before you started outputting which i think should be the case
      // and a better design. and this also helps some other stages prolly (right now i do reordering for that reason, reordering wouldnt be necessary with this design).
      // but im going with the post patch approach because it is easier to implement for now. if i need the ids to be fully generated for some other reason then i will change it but for now it is okay Clueless.
      //
      //                - apila, 06/05/26
      //
      array_add(*b, SSA_ID_BOUND_PLACEHOLDER);
      array_add(*b, 0);
   }

   if type == {
      case .Task;
      case .Mesh;
      case .Fragment;
      case .Rgen;
      case .Rchit;
      case .Rmiss;
      case .Rahit;
      case .Rint;
      case .Rcall;
      case .Compute;
      case; assert(false, "not yet implemented! following code is not written for this type in mind yet. type: %", type);
   }

   // capabilities
   {
      WriteSingleInstruction(*b, .Capability, SpvCapability.Int64);
      WriteSingleInstruction(*b, .Capability, SpvCapability.Int8);
      WriteSingleInstruction(*b, .Capability, SpvCapability.UntypedPointersKHR);
      WriteSingleInstruction(*b, .Capability, SpvCapability.DescriptorHeapEXT);
      WriteSingleInstruction(*b, .Capability, SpvCapability.PhysicalStorageBufferAddresses);
      WriteSingleInstruction(*b, .Capability, SpvCapability.StorageImageWriteWithoutFormat);

      if type == {
         case .Task; #through;
         case .Mesh; {
            WriteSingleInstruction(*b, .Capability, SpvCapability.MeshShadingEXT);
         }

         case .Fragment; {
            WriteSingleInstruction(*b, .Capability, SpvCapability.MeshShadingEXT);
            WriteSingleInstruction(*b, .Capability, SpvCapability.Shader);
         }

         case .Rchit; #through;
         case .Rmiss; #through;
         case .Rahit; #through;
         case .Rint; #through;
         case .Rcall; #through;
         case .Rgen; {
            WriteSingleInstruction(*b, .Capability, SpvCapability.RayTracingKHR);
         }

         case .Compute; {
            WriteSingleInstruction(*b, .Capability, SpvCapability.Shader);
         }

         case; assert(false, "should be unreachable because of the if check above.");
      }

      if (data.usesInt64Atomics) WriteSingleInstruction(*b, .Capability, SpvCapability.Int64Atomics);
      if (data.usesDemote)       WriteSingleInstruction(*b, .Capability, SpvCapability.DemoteToHelperInvocation);
      if (data.usesImageQuery)   WriteSingleInstruction(*b, .Capability, SpvCapability.ImageQuery);
      if (data.usesImageReadWithoutFormat) WriteSingleInstruction(*b, .Capability, SpvCapability.StorageImageReadWithoutFormat);

      // the capabilities of the types that are used (int8 is always declared)
      {
         uses: NumericUses;
         visited: VisitedTypes;
         for ssaId, identifier: data.identifierToSSAId {
            if (identifier.type == ._Type) CollectNumericUses(identifier._type, *uses, *visited);
         }

         // the type of a noted variable is written lazily, if none of its members are used the type doesnt have an id yet.
         for data.interfaceVariableIdentifiers  CollectNumericUses(GetNodeType(it.variable.declaration), *uses, *visited);
         for data.rayPayloadVariableIdentifiers  CollectNumericUses(it.variable.declaration.type, *uses, *visited);
         if (data.incomingRayPayloadVariableIdentifier.type != .Invalid) CollectNumericUses(data.incomingRayPayloadVariableIdentifier.variable.declaration.type, *uses, *visited);

         // Int8 and Int16 dont allow 8 and 16 bit types in buffer, push constant or input/output memory. those need their own capabilities.
         // the pointers are taken from the walk above and not from identifierToSSAId because the pointer types of struct members are not in there yet.
         // pointers inside the pointee are not followed since what they point to is in their own storage class. they are in uses.pointers too.
         for tip: uses.pointers {
            pointeeUses: NumericUses;
            pointeeVisited: VisitedTypes;
            defer deinit(*pointeeVisited);
            CollectNumericUses(tip.pointerTo, *pointeeUses, *pointeeVisited, followPointers = false);

            if tip.storageClass == {
               case .StorageBuffer; #through;
               case .PhysicalStorageBuffer;
                  if (pointeeUses.integers8) {
                     RequireCapability(*data, .StorageBuffer8BitAccess);
                     RequireExtension(*data, "SPV_KHR_8bit_storage");
                  }
                  if (pointeeUses.integers16) {
                     RequireCapability(*data, .StorageBuffer16BitAccess);
                     RequireExtension(*data, "SPV_KHR_16bit_storage");
                  }

               case .PushConstant;
                  if (pointeeUses.integers8) {
                     RequireCapability(*data, .StoragePushConstant8);
                     RequireExtension(*data, "SPV_KHR_8bit_storage");
                  }
                  if (pointeeUses.integers16) {
                     RequireCapability(*data, .StoragePushConstant16);
                     RequireExtension(*data, "SPV_KHR_16bit_storage");
                  }

               case .Input; #through;
               case .Output;
                  // there is no 8 bit equivalent. 8 bit types cant be inputs or outputs at all.
                  if (pointeeUses.integers16) {
                     RequireCapability(*data, .StorageInputOutput16);
                     RequireExtension(*data, "SPV_KHR_16bit_storage");
                  }
            }
         }

         if (uses.integers16) WriteSingleInstruction(*b, .Capability, SpvCapability.Int16);
         if (uses.floats64)   WriteSingleInstruction(*b, .Capability, SpvCapability.Float64);
      }
      for GetUsedBuiltinVariables(*data) {
         builtIn := BUILTIN_VARIABLES[it].builtIn;
         if (builtIn == .SampleId) WriteSingleInstruction(*b, .Capability, SpvCapability.SampleRateShading);
         if (builtIn == .SubgroupSize || builtIn == .SubgroupLocalInvocationId || builtIn == .NumSubgroups || builtIn == .SubgroupId)  RequireCapability(*data, .GroupNonUniform);
         if (builtIn == .HitTriangleVertexPositionsKHR) {
            RequireCapability(*data, .RayTracingPositionFetchKHR);
            RequireExtension(*data, "SPV_KHR_ray_tracing_position_fetch");
         }
         if (builtIn == .BaryCoordKHR || builtIn == .BaryCoordNoPerspKHR) {
            RequireCapability(*data, .FragmentBarycentricKHR);
            RequireExtension(*data, "SPV_KHR_fragment_shader_barycentric");
         }
      }

      for data.capabilities  WriteSingleInstruction(*b, .Capability, it);
   }

   // extensions
   {
      WriteSingleInstruction(*b, .Extension, "SPV_EXT_descriptor_heap");
      WriteSingleInstruction(*b, .Extension, "SPV_KHR_untyped_pointers");
      WriteSingleInstruction(*b, .Extension, "SPV_KHR_physical_storage_buffer");

      if type == {
         case .Task; #through;
         case .Fragment; #through;
         case .Mesh; {
            WriteSingleInstruction(*b, .Extension, "SPV_EXT_mesh_shader");
         }

         case .Rmiss; #through;
         case .Rchit; #through;
         case .Rahit; #through;
         case .Rint; #through;
         case .Rcall; #through;
         case .Rgen; {
            WriteSingleInstruction(*b, .Extension, "SPV_KHR_ray_tracing");
         }
      }

      for data.extensions  WriteSingleInstruction(*b, .Extension, it);
   }

   WriteSingleInstruction(*b, .ExtInstImport, data.glslStd450, "GLSL.std.450");
   if (data.debugPrintfSet != 0)  WriteSingleInstruction(*b, .ExtInstImport, data.debugPrintfSet, "NonSemantic.DebugPrintf");
   WriteSingleInstruction(*b, .MemoryModel, SpvAddressingModel.PhysicalStorageBuffer64, SpvMemoryModel.GLSL450);

   // entry point
   // since spirv 1.4 the interface is all the global variables the entry point uses
   {
      operands: [..] Any;

      executionModel: SpvExecutionModel;
      name: string;
      if type == {
         case .Task;       executionModel = .TaskEXT;            name = "ApilaTS";
         case .Mesh;       executionModel = .MeshEXT;            name = "ApilaMS";
         case .Fragment;   executionModel = .Fragment;           name = "ApilaFS";
         case .Compute;    executionModel = .GLCompute;          name = "ApilaCS";
         case .Rgen;       executionModel = .RayGenerationKHR;   name = "ApilaRgen";
         case .Rchit;      executionModel = .ClosestHitKHR;      name = "ApilaRchit";
         case .Rmiss;      executionModel = .MissKHR;            name = "ApilaRmiss";
         case .Rahit;      executionModel = .AnyHitKHR;          name = "ApilaRahit";
         case .Rint;       executionModel = .IntersectionKHR;    name = "ApilaRint";
         case .Rcall;      executionModel = .CallableKHR;        name = "ApilaRcall";
         case; assert(false, "should have been unreachable because of the if check above.");
      }

      array_add(*operands, executionModel);
      array_add(*operands, GetSSAId(*data, .{ type = .Function, function = header }));
      array_add(*operands, name);

      // it is before the heaps: spirv-val (v2026.4) crashes (std::out_of_range) if a builtin block comes after the untyped heap variables in the interface. the order doesnt matter otherwise
      if (type == .Mesh && table_contains(*data.identifierToSSAId, meshPrimitivesVariableIdentifier))  array_add(*operands, GetSSAId(*data, meshPrimitivesVariableIdentifier));
      array_add(*operands, GetSSAId(*data, imageHeapVariableIdentifier));
      array_add(*operands, GetSSAId(*data, samplerHeapVariableIdentifier));
      array_add(*operands, GetSSAId(*data, data.shaderDataPointerVariableIdentifier));

      if type == {
         case .Task;
            array_add(*operands, GetSSAId(*data, meshPipelinePushDataVariableIdentifier));

         case .Mesh;
            array_add(*operands, GetSSAId(*data, meshPipelinePushDataVariableIdentifier));
            array_add(*operands, GetSSAId(*data, meshVerticesVariableIdentifier));
            array_add(*operands, GetSSAId(*data, meshPrimitiveIndicesIdentifiers[data.primitiveTopology]));
            array_add(*operands, GetSSAId(*data, data.meshVertexOutVariableIdentifier));
            array_add(*operands, GetSSAId(*data, data.meshPrimitiveOutVariableIdentifier));

         case .Fragment;
            array_add(*operands, GetSSAId(*data, meshPipelinePushDataVariableIdentifier));
            array_add(*operands, GetSSAId(*data, data.fragmentVertexInVariableIdentifier));
            array_add(*operands, GetSSAId(*data, data.fragmentPrimitiveInVariableIdentifier));
            for data.fragmentOutputIdentifiers  array_add(*operands, ac(GetSSAId(*data, it)));

         case .Compute;
            array_add(*operands, GetSSAId(*data, computePipelinePushDataVariableIdentifier));

         case .Rgen; #through;
         case .Rchit; #through;
         case .Rmiss; #through;
         case .Rahit; #through;
         case .Rint; #through;
         case .Rcall;
            array_add(*operands, GetSSAId(*data, rtxPipelinePushDataVariableIdentifier));
            if (data.incomingRayPayloadVariableIdentifier.type != .Invalid) array_add(*operands, GetSSAId(*data, data.incomingRayPayloadVariableIdentifier));
            for data.rayPayloadVariableIdentifiers  array_add(*operands, ac(GetSSAId(*data, it)));
      }

      for GetUsedBuiltinVariables(*data)        array_add(*operands, ac(GetSSAId(*data, builtinVariableIdentifiers[it])));
      for data.interfaceVariableIdentifiers     array_add(*operands, ac(GetSSAId(*data, it)));

      WriteSingleInstruction(*b, .EntryPoint, .. operands);
   }

   // execution modes
   if type == {
      case .Task; {
         WriteSingleInstruction(
            *b,
            .ExecutionModeId,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.LocalSizeId,
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[0], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[1], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[2], bitSize = 32 } })
         );
      }

      case .Mesh; {
         WriteSingleInstruction(
            *b,
            .ExecutionModeId,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.LocalSizeId,
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[0], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[1], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[2], bitSize = 32 } })
         );
         WriteSingleInstruction(
            *b,
            .ExecutionMode,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.OutputVertices,
            data.maxVertices
         );
         WriteSingleInstruction(
            *b,
            .ExecutionMode,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.OutputPrimitivesEXT,
            data.maxPrimitives
         );
         WriteSingleInstruction(
            *b,
            .ExecutionMode,
            GetSSAId(*data, .{ type = .Function, function = header }),
            ToSpirvOutputTopology(data.primitiveTopology)
         );
      }

      case .Fragment; {
         WriteSingleInstruction(
            *b,
            .ExecutionMode,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.OriginUpperLeft
         );

         for GetUsedBuiltinVariables(*data) {
            if (BUILTIN_VARIABLES[it].builtIn == .FragDepth)  WriteSingleInstruction(*b, .ExecutionMode, GetSSAId(*data, .{ type = .Function, function = header }), SpvExecutionMode.DepthReplacing);
         }
      }

      case .Rgen; {
         // nothing i guess Clueless
      }

      case .Rchit; {
         // nothing i guess Clueless
      }

      case .Rmiss; #through;
      case .Rahit; #through;
      case .Rint; #through;
      case .Rcall; {
         // nothing i guess Clueless
      }

      case .Compute; {
         WriteSingleInstruction(
            *b,
            .ExecutionModeId,
            GetSSAId(*data, .{ type = .Function, function = header }),
            SpvExecutionMode.LocalSizeId,
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[0], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[1], bitSize = 32 } }),
            GetSSAId(*data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx data.workgroupSize[2], bitSize = 32 } })
         );
      }

      case; assert(false, "should have been unreachable because of the outer case.");
   }


   // skip debug info



   // debug (the format strings of DebugPrint)
   for data.debugStrings  WriteSingleInstruction(*b, .String, it.ssaId, it.text);

   // annotations (decorations)
   #if SPIRV_BUILDER_TYPE == .String {
      print_to_builder(*b, "\n; annotations (decorations)\n");
   }

   if (type == .Mesh) {
      WriteSingleInstruction(
         *b,
         .Decorate,
         GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) SpirvIntrinsics.MeshPerVertex }),
         SpvDecoration.Block
      );
      WriteSingleInstruction(
         *b,
         .MemberDecorate,
         GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) SpirvIntrinsics.MeshPerVertex }),
         0,
         SpvDecoration.BuiltIn,
         SpvBuiltIn.Position
      );
      WriteSingleInstruction(
         *b,
         .MemberDecorate,
         GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) SpirvIntrinsics.MeshPerVertex }),
         1,
         SpvDecoration.BuiltIn,
         SpvBuiltIn.PointSize
      );

      // the members of the per primitive builtins are per primitive (they have to be decorated so, like the other per primitive outputs)
      if (table_contains(*data.identifierToSSAId, meshPrimitivesVariableIdentifier)) {
         perPrimitiveSSAId := GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) SpirvIntrinsics.MeshPerPrimitive });
         WriteSingleInstruction(*b, .Decorate, perPrimitiveSSAId, SpvDecoration.Block);
         for SpvBuiltIn.[.PrimitiveId, .Layer, .ViewportIndex, .CullPrimitiveEXT] {
            WriteSingleInstruction(*b, .MemberDecorate, perPrimitiveSSAId, it_index, SpvDecoration.BuiltIn, it);
            WriteSingleInstruction(*b, .MemberDecorate, perPrimitiveSSAId, it_index, SpvDecoration.PerPrimitiveEXT);
         }
      }
   }

   //
   // i say location 0, and location 1. but idk if this is correct. for example glsl disallows this if meshVertexOut is a struct with more than one member
   // saying that there is an overlap. slang generates a location decoration for each member of the struct seperately.
   // i wrote the spirv assembly then assembled it and it worked. so idk. also spirv-val didnt complain about anything. so im gonn keep this for now
   // but i feel like this is wrong.
   // also in the specs there is no mention of this. it just says it applies to variables or struct members.
   // this overlap thingy happens if you use matrices as well. but there is no documentation for this so idk how to handle it other than reverse engineer and find out which sucks
   //
   // update: https://docs.vulkan.org/spec/latest/chapters/interfaces.html#interfaces-iointerfaces-limits
   // you can use 128 bit per location. one location has four components you can assign members to components
   // each component 32 bit.
   // so i cant say meshPrimitiveOut has location 1. i need to calculate its location from MeshVertexOut struct.
   // look for an implementation in glslangValidator, they must have something similar.
   //
   if type == {
      case .Mesh; {
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.meshVertexOutVariableIdentifier),
            SpvDecoration.Location,
            0
         );
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.meshPrimitiveOutVariableIdentifier),
            SpvDecoration.Location,
            data.locationsConsumedByPerVertexUserStruct
         );
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.meshPrimitiveOutVariableIdentifier),
            SpvDecoration.PerPrimitiveEXT
         );
      }

      case .Fragment; {
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.fragmentVertexInVariableIdentifier),
            SpvDecoration.Location,
            0
         );
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.fragmentPrimitiveInVariableIdentifier),
            SpvDecoration.Location,
            data.locationsConsumedByPerVertexUserStruct
         );
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, data.fragmentPrimitiveInVariableIdentifier),
            SpvDecoration.PerPrimitiveEXT
         );
      }

      case .Rgen; {
         // nothing i guess. there is no Location stuff in rgen.
      }

      case .Rchit; {
         // nothing i guess. there is no Location stuff in rgen.
      }

      case .Rmiss; #through;
      case .Rahit; #through;
      case .Rint; #through;
      case .Rcall; {
         // nothing i guess. there is no Location stuff in rgen.
      }

      case .Task; #through;
      case .Compute; {
         // no inputs or outputs
      }

      case; assert(false, "should have been unreachable because of the outer case.");
   }

   // print_to_builder(*b, "OpDecorate \%% Block\n",
   //                      GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) PushData })
   // );
   // print_to_builder(*b, "OpMemberDecorate \%% 0 Offset 0\n", // task data pointer
   //                      GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) PushData })
   // );
   // print_to_builder(*b, "OpMemberDecorate \%% 1 Offset 8\n", // mesh data pointer
   //                      GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) PushData })
   // );
   // print_to_builder(*b, "OpMemberDecorate \%% 2 Offset 16\n", // fragment data pointer
   //                      GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) PushData })
   // );
   GetSSAId(*data, .{ type = ._Type, _type = cast(*Type_Info) MeshPipelinePushData });

   if (type == .Mesh) {
      WriteSingleInstruction(
         *b,
         .Decorate,
         GetSSAId(*data, meshPrimitiveIndicesIdentifiers[data.primitiveTopology]),
         SpvDecoration.BuiltIn,
         MESH_PRIMITIVE_INDICES[data.primitiveTopology].builtIn
      );
   }

   for GetUsedBuiltinVariables(*data) {
      WriteSingleInstruction(
         *b,
         .Decorate,
         GetSSAId(*data, builtinVariableIdentifiers[it]),
         SpvDecoration.BuiltIn,
         BUILTIN_VARIABLES[it].builtIn
      );

      // integer inputs of fragment shaders are not interpolated
      builtinType := builtinVariableIdentifiers[it].variable.declaration.type;
      if (type == .Fragment && BUILTIN_VARIABLES[it].storageClass == .Input && IsIntScalarOrVector(builtinType)) {
         WriteSingleInstruction(*b, .Decorate, GetSSAId(*data, builtinVariableIdentifiers[it]), SpvDecoration.Flat);
      }
   }

   WriteSingleInstruction(
      *b,
      .Decorate,
      GetSSAId(*data, imageHeapVariableIdentifier),
      SpvDecoration.BuiltIn,
      SpvBuiltIn.ResourceHeapEXT
   );
   WriteSingleInstruction(
      *b,
      .Decorate,
      GetSSAId(*data, samplerHeapVariableIdentifier),
      SpvDecoration.BuiltIn,
      SpvBuiltIn.SamplerHeapEXT
   );

   // the shader data pointer is assumed not to alias with the other buffer pointers (__push_data__.meshData is only used to initialize it).
   // the GLSL450 memory model assumes no aliasing for an undecorated variable too, Restrict makes it explicit.
   WriteSingleInstruction(
      *b,
      .Decorate,
      GetSSAId(*data, data.shaderDataPointerVariableIdentifier),
      SpvDecoration.RestrictPointer
   );

   // every other buffer pointer may point to the same memory as another one, like in jai (see NoteBufferPointerDeclaration)
   for data.aliasedPointerDeclarations  WriteSingleInstruction(*b, .Decorate, it, SpvDecoration.AliasedPointer);
   for data.aliasedDeclarations         WriteSingleInstruction(*b, .Decorate, it, SpvDecoration.Aliased);

   if (type == .Fragment) {
      for data.fragmentOutputIdentifiers {
         WriteSingleInstruction(
            *b,
            .Decorate,
            GetSSAId(*data, it),
            SpvDecoration.Location,
            it_index
         );
      }
   }

   // need to copy because GetSSAId might modify identifierToSSAId while iterating over it      - apila, 09/09/26
   // runtime arrays
   runtimeArrays: [..] Identifier;
   for ssaId, identifier: data.identifierToSSAId {
      if (identifier.type != ._Type) continue;

      type := identifier._type;
      if (type.type != TYPE_INFO_RUNTIME_ARRAY_TAG) continue;

      array_add(*runtimeArrays, identifier);
   }

   for identifier: runtimeArrays {
      WriteRuntimeArrayStrideDecoration(*data, *b, identifier);
   }


   // Types, variables and constants
   //
   // the reason i need a seperate array is that WriteTypeOrVariableOrConstant might modify CompilationData.identifierToSSAId
   // i can avoid this and can make sure that all the identifiers are already added into CompilationData.identifierToSSAId before calling
   // WriteTypeOrVariableOrConstant but there is no need. WriteTypeOrVariableOrConstant is recursive so it suffices to iterate over what has been seen so far
   //             - apila, 13/04/26
   //
   typesConstantsVariables: [..] Identifier;
   for ssaId, identifier: data.identifierToSSAId {
      array_add(*typesConstantsVariables, identifier);
   }

   typesConstantsVariablesBuilder: BuilderType;

   #if SPIRV_BUILDER_TYPE == .String {
      print_to_builder(*b, "\n; Types, variables and constants\n");
   }

   for typesConstantsVariables {
      WriteTypeOrVariableOrConstant(*data, *typesConstantsVariablesBuilder, it);
   }


   // struct annotate infos
   #if SPIRV_BUILDER_TYPE == .String {
      print_to_builder(*b, "\n; struct annotate infos\n");
   }

   // fixed arrays used in buffers. local ones are decorationless copies (see decorationlessArrays)
   for ssaId, identifier: data.identifierToSSAId {
      if (identifier.type != ._Type) continue;
      if (identifier._type.type != .ARRAY) continue;

      tia := cast(*Type_Info_Array) identifier._type;
      if (tia.array_type != .FIXED || IsDecorationlessArray(tia) || IsMatrixType(tia)) continue;

      // jai lays out arrays with a stride of size_of(element)
      // using ssaId instead of GetSSAId because this loop iterates over identifierToSSAId, which GetSSAId may modify.
      WriteSingleInstruction(*b, .Decorate, ssaId, SpvDecoration.ArrayStride, tia.element_type.runtime_size);
   }

   structsToAnnotate: [..] Identifier;
   for ssaId, identifier: data.identifierToSSAId {
      if (identifier.type != ._Type) continue;
      ti := cast(*Type_Info) identifier._type;
      if (!(ti.type == .STRUCT || (ti.type == .ARRAY && ti.(*Type_Info_Array).array_type == .VIEW && !IsDecorationlessArray(ti)))) continue;

      if (CompareType(identifier._type, cast(*Type_Info) SpirvIntrinsics.MeshPerVertex))  continue; // builtin struct handled seperately
      if (CompareType(identifier._type, cast(*Type_Info) SpirvIntrinsics.MeshPerPrimitive)) continue; // builtin struct handled seperately
      if (IsMatrixType(identifier._type))                                 continue;
      _, isNumeric := GetNumericInfo(identifier._type);
      if (isNumeric)                                                      continue;
      if (CompareType(identifier._type, cast(*Type_Info) __Image__))      continue;
      if (CompareType(identifier._type, cast(*Type_Info) __Sampler__))    continue;
      if (CompareType(identifier._type, cast(*Type_Info) __TLAS__))       continue;
      if (IsRayQueryOrHitObject(identifier._type))                        continue;

      array_add(*structsToAnnotate, identifier);
   }

   for identifier: structsToAnnotate {
      // can be either Type_Info_Struct or Type_Info_Array with array type .VIEW;

      type := identifier._type;
      if type.type == {
         case .STRUCT; {
            annotateInfo := GetAnnotateInfoFromStruct(type);
            tis := type.(*Type_Info_Struct);

            // the stage inputs and outputs dont have offsets, they use the decorationless copy of the struct (see GetInterfaceType)

            // idk about the Block decoration.
            // i think it is not needed for any struct other than push constant block.
            // there is a problem that you cannot nest structs if both of them are decorated with Block.
            // i forgor why i introduced TypeInfoDecorationlessCopyOfStruct, is it because of Offset or Block? if it is because of Block
            // then i think it is not needed too.
            //       - apila, 24/09/26

            if (CompareType(type, type_info(RtxPipelinePushData)) || CompareType(type, type_info(MeshPipelinePushData)) || CompareType(type, type_info(ComputePipelinePushData))) {
               WriteSingleInstruction(
                  *b,
                  .Decorate,
                  GetSSAId(*data, identifier),
                  SpvDecoration.Block
               );
            }

            for GetSpirvStructMembers(tis) {
               WriteSingleInstruction(
                  *b,
                  .MemberDecorate,
                  GetSSAId(*data, identifier),
                  it_index,
                  SpvDecoration.Offset,
                  it.offset_in_bytes
               );

               // the layout of a matrix is decorated on the member, also when the member is an array of matrices ([2] mat4, [2][3] mat3...)
               matrixType := it.type;
               while (matrixType.type == .ARRAY && (cast(*Type_Info_Array) matrixType).array_type == .FIXED && !IsMatrixType(matrixType)) {
                  matrixType = (cast(*Type_Info_Array) matrixType).element_type;
               }

               if (IsMatrixType(matrixType)) {
                  WriteSingleInstruction(
                     *b,
                     .MemberDecorate,
                     GetSSAId(*data, identifier),
                     it_index,
                     SpvDecoration.ColMajor
                  );

                  vectorType := GetMatrixVector(matrixType);
                  vectorSize := GetVectorSize(vectorType);

                  WriteSingleInstruction(
                     *b,
                     .MemberDecorate,
                     GetSSAId(*data, identifier),
                     it_index,
                     SpvDecoration.MatrixStride,
                     vectorSize
                  );
               }
            }
         }

         case .ARRAY; {
            tia := type.(*Type_Info_Array);
            assert(tia.array_type == .VIEW);

            // struct { count: int; data: *type };

            WriteSingleInstruction(
               *b,
               .MemberDecorate,
               GetSSAId(*data, identifier),
               ARRAY_VIEW_COUNT_FIELD_INDEX,
               SpvDecoration.Offset,
               type_info(Array_View_64).members[ARRAY_VIEW_COUNT_FIELD_INDEX].offset_in_bytes
            );

            WriteSingleInstruction(
               *b,
               .MemberDecorate,
               GetSSAId(*data, identifier),
               ARRAY_VIEW_DATA_FIELD_INDEX,
               SpvDecoration.Offset,
               type_info(Array_View_64).members[ARRAY_VIEW_DATA_FIELD_INDEX].offset_in_bytes
            );
         }

         case; assert(false, "unreachable");
      }
   }

   AppendAndStealBuffers(*b, *typesConstantsVariablesBuilder);


   // functions
   #if SPIRV_BUILDER_TYPE == .String {
      print_to_builder(*b, "\n; functions\n");
   }

   AppendAndStealBuffers(*b, *functionsBuilder);

   #if SPIRV_BUILDER_TYPE == {
      case .String;
         spirvasm := builder_to_string(*b);
         spirvContext := spvContextCreate(.SPV_ENV_VULKAN_1_4);
         defer spvContextDestroy(spirvContext);

         spirvOut: spv_binary;
         spirvDiagnostics: spv_diagnostic;
         spirvResult := spvTextToBinary(spirvContext, spirvasm.data, xx spirvasm.count, *spirvOut, *spirvDiagnostics);
         assert(spirvResult == .SUCCESS, "result: %", spirvResult);

         WORD_LENGTH :: size_of(type_of(spirvOut.code.*));
         assert(WORD_LENGTH == 4, "WORD_LENGTH: %", WORD_LENGTH);

         return .{
            data = xx spirvOut.code,
            count = xx spirvOut.wordCount * WORD_LENGTH
         }, null;

      case .Byte;
         assert(b[3] == SSA_ID_BOUND_PLACEHOLDER);
         b[3] = xx (data.ssaIota + 1); // +1 because bound is not inclusive

         return .{
            data = xx b.data,
            count = b.count * size_of(type_of(b[69])),
         }, null;

      case; assert(false, "not yet implemented! type: %", SPIRV_BUILDER_TYPE);
   }
}

// in depth first order
CalculateLocationsConsumed :: (T: *Type_Info) -> int {
   Helper :: (type: *Type_Info, accumulator: *int) {
      info, isNumeric := GetNumericInfo(type);
      if (isNumeric && info.kind != .Bool) {
         // 64 bit vectors with more than two components consume two locations
         accumulator.* += ifx info.bitSize == 64 && info.components > 2 then 2 else 1;
         return;
      }

      #if false {}
      else if (CompareType(type, cast(*Type_Info) f32x2x2)) { accumulator.* += 2; return; }
      else if (CompareType(type, cast(*Type_Info) f32x3x3)) { accumulator.* += 3; return; }
      else if (CompareType(type, cast(*Type_Info) f32x4x4)) { accumulator.* += 4; return; }
      else if (CompareType(type, cast(*Type_Info) f32x3x4)) { accumulator.* += 4; return; }

      ti := cast(*Type_Info) type;
      if (ti.type == .STRUCT) {
         tis := cast(*Type_Info_Struct) ti;
         for GetStructMembers(tis) {
            Helper(it.type, accumulator);
         }

         return;
      }

      // each element of an array consumes its own locations
      if (ti.type == .ARRAY && (cast(*Type_Info_Array) ti).array_type == .FIXED) {
         tia := cast(*Type_Info_Array) ti;
         elementLocations := 0;
         Helper(tia.element_type, *elementLocations);
         accumulator.* += elementLocations * tia.array_count;
         return;
      }

      // if i reached here then it means there is a member with a weird type
      assert(false, "if it is bool then it is not allowed. you need to pass an int or something. type: %\n", type.*);
   }

   result := 0;
   Helper(T, *result);
   return result;
}

//
// create a function AssignLocationsAndComponents :: (T: Type) where T is a struct.
// each location has 4 32bits, and each 32bits is also called a component. one location has 4 components.
// you should assign each struct member recursively (in depth first order) to a location and a component
// only numeric types are allowed (int or float). matrices are treated as if it was an array.
// 32bit vectors must be entirely in a single location. for example a vec4 has to be in a single location
// you can pack a float and a vec3 in a single location tho.
// 64bit vectors (eg. dvec4) then goes into two locations. one 64bit takes two components
// https://vulkan.lunarg.com/doc/view/1.4.313.0/windows/antora/guide/latest/location_component_interface.html
//
// implementation detail i am thinking of is have a cursor that starts at location 0, component 0, and increments as it traverses through
// the members of a struct in depth first order.
//
// idk the component thingy doesnt work properly even in glsl. better avoid it. maybe a driver bug. am just gonna use locations.
// also PerPrimitiveEXT decoration, specs says, can be applied to struct members but it doesnt work.
// so im gonna have two out variables and entire variable is gonna be decorated with PerPrimitiveEXT, the other variable will be per vertex by default.
// my experiments show that if you dont mix the perprimitve thing and per vertex things in the same location then it is fine you can use components
// but when you use them in the same location even if there is no component overlap it misbehaves.
// i couldnt figure out how the usage is with the struct members so im gonna just apply this to variables and calculate the next available location for the next varaible
// but i want to figure that one out. probably in the future if i have time.
// the docs are conflicting too. it says PerPrimitiveEXT can only be applied to a varaible then it says it can be applied to either a variable or a struct member https://github.khronos.org/SPIRV-Registry/extensions/EXT/SPV_EXT_mesh_shader.html
//
//             - apila, 04/04/26
//

SSA_ID_BOUND_PLACEHOLDER: u32 : 69_420_31;

// returns true if an entry is created, false if already exists
CreateFunctionDependencyEntryIfNotExists :: (table: *Table, entry: *Code_Procedure_Header) -> bool {
   pointer, newlyAdded := find_or_add(table, entry);
   if (newlyAdded) {
      // just putting .[] didn't work (neither .{}). compiler bug? idk.
      value: [..] *Code_Procedure_Header;
      pointer.* = value;
   }

   return newlyAdded;
}

// returns true if added, false if already exists
AddFunctionDependency :: (table: *Table, dependant: *Code_Procedure_Header, dependency: *Code_Procedure_Header) -> bool {
   pointer := find_or_add(table, dependant);
   newlyAdded := array_add_if_unique(pointer, dependency);
   return newlyAdded;
}

AddTypeDependency :: (table: *Table, dependant: Identifier, dependency: Identifier) {
   pointer := find_or_add(table, dependant);
   newlyAdded := array_add_if_unique(pointer, dependency, IdentifierCompare);
   assert(newlyAdded);
}

WriteRuntimeArrayStrideDecoration :: (data: *CompilationData, b: *BuilderType, identifier: Identifier) {
   assert(identifier.type == ._Type);
   tira := cast(*TypeInfoRuntimeArray) identifier._type;

   #if DESCRIPTOR_STRIDE_MODE == .Byte {
      assert(CompareType(tira.elementType, cast(*Type_Info) u8), "element type: %", tira.elementType.*);
      WriteSingleInstruction(b, .Decorate, GetSSAId(data, identifier), SpvDecoration.ArrayStride, 1);
   } else #if DESCRIPTOR_STRIDE_MODE == .DescriptorSize {
      strideIdentifier: Identifier = .{ type = .ConstantSizeOf, constantSizeOf = tira.elementType };
      AddTypeDependency(*data.extraTypeDependencies, identifier, strideIdentifier);
      WriteSingleInstruction(b, .DecorateId, GetSSAId(data, identifier), SpvDecoration.ArrayStrideIdEXT, GetSSAId(data, strideIdentifier));
   } else {
      #assert(false, "not implemented!");
   }
}

AddFixedArray :: (typeName: string, size: int, elementTypeName: string) {
   codeString := sprint("% :: [%] %;", typeName, size, elementTypeName);
   add_build_string(codeString, -1);
}

AppendBuffers :: (builder: *BuilderType, appendFrom: *BuilderType) {
   #if SPIRV_BUILDER_TYPE == .String {
      s := builder_to_string(appendFrom, do_reset = false);
      append(builder, s);
   } else #if SPIRV_BUILDER_TYPE == .Byte {
      array_add(builder, .. stealFrom.*);
   } else {
      #assert(false, "not implemented yet! type: %", SPIRV_BUILDER_TYPE);
   }
}

AppendAndStealBuffers :: (builder: *BuilderType, stealFrom: *BuilderType) {
   #if SPIRV_BUILDER_TYPE == .String {
      append_and_steal_buffers(builder, stealFrom);
   } else #if SPIRV_BUILDER_TYPE == .Byte {
      array_add(builder, .. stealFrom.*);
      array_reset(stealFrom);
   } else {
      #assert(false, "not implemented yet! type: %", SPIRV_BUILDER_TYPE);
   }
}

IsBranchInstruction :: inline (op: SpvOp) -> bool {
   if op == {
      case .BranchConditional; return true;
      case .Branch;            return true;
      case .Switch;            return true;
      case; return false;
   }
}

IsFunctionTerminationInstruction :: inline (op: SpvOp) -> bool {
   if op == {
      case .Return;              return true;
      case .ReturnValue;         return true;
      case .Kill;                return true;
      case .Unreachable;         return true;
      case .TerminateInvocation; return true;
      case .IgnoreIntersectionKHR;  return true;
      case .TerminateRayKHR;        return true;
      case .EmitMeshTasksEXT;       return true;
      case; return false;
   }
}

IsBlockTerminationInstruction :: inline (op: SpvOp) -> bool {
   return IsBranchInstruction(op) || IsFunctionTerminationInstruction(op);
}

WriteSingleInstructionIfReachable :: (b: *BuilderType, blockReachableFlag: *bool, op: SpvOp, operands: ..Any) {
   if (op == .Label) blockReachableFlag.* = true;
   if (!blockReachableFlag.*) return;

   defer if (IsBlockTerminationInstruction(op)) {
      blockReachableFlag.* = false;
   }

   WriteSingleInstruction(b, op, .. operands);
}

// i think it is fine to do == on *Type_Info here since all the types come from metaprogram workspace Clueless    - apila, 23/05/26
WriteSingleInstruction :: (b: *BuilderType, op: SpvOp, operands: ..Any) {
   for operands {
      if (it.type != cast(*Type_Info) SSAId) continue;
      assert(!IsUnionAddress(it.value_pointer.(*SSAId).*), "% cant use the address of a member of a union that is not in buffer memory, it is not a pointer in spirv (see UnionAddress)", op);
      assert(!IsVectorPart(it.value_pointer.(*SSAId).*), "% cant use the address of a part of a vector (*v.xy) that is not in buffer memory, it is not a pointer in spirv (see VectorPart)", op);
   }

   #if SPIRV_BUILDER_TYPE == .String {
      if op == {
         case .Capability; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SpvCapability);

            capability := operands[0].value_pointer.(*SpvCapability).*;

            capabilityString := SpvCapabilityToString(capability);
            print_to_builder(b, "OpCapability %\n", capabilityString);
         }

         case .Extension; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) string);

            extension := operands[0].value_pointer.(*string).*;

            print_to_builder(b, "OpExtension \"%\"\n", extension);
         }

         case .ExtInstImport; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) string);

            result := operands[0].value_pointer.(*SSAId).*;
            import := operands[1].value_pointer.(*string).*;

            print_to_builder(b, "\%% = OpExtInstImport \"%\"\n", result, import);
         }

         case .String; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) string);

            result := operands[0].value_pointer.(*SSAId).*;
            text := operands[1].value_pointer.(*string).*;

            print_to_builder(b, "\%% = OpString \"", result);
            for 0..text.count - 1 {
               if (text[it] == #char "\"" || text[it] == #char "\\") print_to_builder(b, "\\");
               print_to_builder(b, "%", string.{ 1, text.data + it });
            }
            print_to_builder(b, "\"\n");
         }

         case .MemoryModel; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SpvAddressingModel);
            assert(operands[1].type == cast(*Type_Info) SpvMemoryModel);

            addressingModel := operands[0].value_pointer.(*SpvAddressingModel).*;
            memoryModel     := operands[1].value_pointer.(*SpvMemoryModel).*;

            addressingModelString := SpvAddressingModelToString(addressingModel);
            memoryModelString := SpvMemoryModelToString(memoryModel);

            print_to_builder(b, "OpMemoryModel % %\n", addressingModelString, memoryModelString);
         }

         case .EntryPoint; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SpvExecutionModel);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) string);

            executionModel := operands[0].value_pointer.(*SpvExecutionModel).*;
            entryPoint     := operands[1].value_pointer.(*SSAId).*;
            name           := operands[2].value_pointer.(*string).*;

            executionModelString := SpvExecutionModelToString(executionModel);

            print_to_builder(b, "OpEntryPoint % \%% \"%\"", executionModelString, entryPoint, name);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", operand);
            }

            print_to_builder(b, "\n");
         }

         case .ExecutionModeId; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvExecutionMode);

            entryPoint    := operands[0].value_pointer.(*SSAId).*;
            executionMode := operands[1].value_pointer.(*SpvExecutionMode).*;

            executionModeString := SpvExecutionModeToString(executionMode);

            print_to_builder(b, "OpExecutionModeId \%% %", entryPoint, executionModeString);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", operand);
            }

            print_to_builder(b, "\n");
         }

         case .ExecutionMode; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvExecutionMode);

            entryPoint    := operands[0].value_pointer.(*SSAId).*;
            executionMode := operands[1].value_pointer.(*SpvExecutionMode).*;

            executionModeString := SpvExecutionModeToString(executionMode);

            print_to_builder(b, "OpExecutionMode \%% %", entryPoint, executionModeString);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);

               operand := operands[it].value_pointer.(*int).*;
               print_to_builder(b, " %", operand);
            }

            print_to_builder(b, "\n");
         }

         case .Decorate; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvDecoration);

            target     := operands[0].value_pointer.(*SSAId).*;
            decoration := operands[1].value_pointer.(*SpvDecoration).*;

            decorationString := SpvDecorationToString(decoration);

            print_to_builder(b, "OpDecorate \%% %", target, decorationString);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int || operands[it].type == cast(*Type_Info) SpvBuiltIn);

               if (operands[it].type == cast(*Type_Info) int) {
                  operand := operands[it].value_pointer.(*int).*;
                  print_to_builder(b, " %", operand);
               } else if (operands[it].type == cast(*Type_Info) SpvBuiltIn) {
                  operand := operands[it].value_pointer.(*SpvBuiltIn).*;
                  operandString := SpvBuiltInToString(operand);
                  print_to_builder(b, " %", operandString);
               }
            }

            print_to_builder(b, "\n");
         }

         case .MemberDecorate; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);
            assert(operands[2].type == cast(*Type_Info) SpvDecoration);

            structType := operands[0].value_pointer.(*SSAId).*;
            member     := operands[1].value_pointer.(*int).*;
            decoration := operands[2].value_pointer.(*SpvDecoration).*;

            decorationString := SpvDecorationToString(decoration);

            print_to_builder(b, "OpMemberDecorate \%% % %", structType, member, decorationString);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SpvBuiltIn || operands[it].type == cast(*Type_Info) int);

               if (operands[it].type == cast(*Type_Info) SpvBuiltIn) {
                  builtin := operands[it].value_pointer.(*SpvBuiltIn).*;
                  builtinString := SpvBuiltInToString(builtin);
                  print_to_builder(b, " %", builtinString);
               } else if (operands[it].type == cast(*Type_Info) int) {
                  operand := operands[it].value_pointer.(*int).*;
                  print_to_builder(b, " %", operand);
               }
            }

            print_to_builder(b, "\n");
         }

         case .DecorateId; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvDecoration);

            target     := operands[0].value_pointer.(*SSAId).*;
            decoration := operands[1].value_pointer.(*SpvDecoration).*;

            decorationString := SpvDecorationToString(decoration);

            print_to_builder(b, "OpDecorateId \%% %", target, decorationString);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               ssaId := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", ssaId);
            }

            print_to_builder(b, "\n");
         }

         case .Constant; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type.type == .INTEGER || operands[2].type.type == .FLOAT);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            value      := operands[2];

            print_to_builder(b, "\%% = OpConstant \%% %\n", result, resultType, value);
         }

         case .TypeInt; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);
            assert(operands[2].type == cast(*Type_Info) int);

            result     := operands[0].value_pointer.(*SSAId).*;
            width      := operands[1].value_pointer.(*int).*;
            signedness := operands[2].value_pointer.(*int).*;

            print_to_builder(b, "\%% = OpTypeInt % %\n", result, width, signedness);
         }

         case .TypeFloat; {
            assert(operands.count == 2 || operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);

            result     := operands[0].value_pointer.(*SSAId).*;
            width      := operands[1].value_pointer.(*int).*;

            print_to_builder(b, "\%% = OpTypeFloat %", result, width);

            if (operands.count == 3) {
               assert(operands[2].type == cast(*Type_Info) SpvFPEncoding);

               encoding := operands[1].value_pointer.(*SpvFPEncoding).*;
               encodingString := SpvFPEncodingToString(encoding);
               print_to_builder(b, " %", encodingString);
            }

            print_to_builder(b, "\n");
         }

         case .TypeVector; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) int);

            result         := operands[0].value_pointer.(*SSAId).*;
            componentType  := operands[1].value_pointer.(*SSAId).*;
            componentCount := operands[2].value_pointer.(*int).*;

            print_to_builder(b, "\%% = OpTypeVector \%% %\n", result, componentType, componentCount);
         }

         case .TypeMatrix; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) int);

            result      := operands[0].value_pointer.(*SSAId).*;
            columnType  := operands[1].value_pointer.(*SSAId).*;
            columnCount := operands[2].value_pointer.(*int).*;

            print_to_builder(b, "\%% = OpTypeMatrix \%% %\n", result, columnType, columnCount);
         }

         case .TypeBool; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeBool\n", result);
         }

         case .TypeStruct; {
            // spirv specs: "It is valid for the structure to have no members"
            assert(operands.count >= 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeStruct", result);

            for 1..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               memberType := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", memberType);
            }

            print_to_builder(b, "\n");
         }

         case .TypeSampledImage; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result    := operands[0].value_pointer.(*SSAId).*;
            imageType := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeSampledImage \%%\n", result, imageType);
         }

         case .TypeSampler; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeSampler\n", result);
         }

         case .TypeImage; {
            assert(operands.count == 8 || operands.count == 9);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvDim);
            assert(operands[3].type == cast(*Type_Info) int);
            assert(operands[4].type == cast(*Type_Info) int);
            assert(operands[5].type == cast(*Type_Info) int);
            assert(operands[6].type == cast(*Type_Info) int);
            assert(operands[7].type == cast(*Type_Info) SpvImageFormat);

            result      := operands[0].value_pointer.(*SSAId).*;
            sampledType := operands[1].value_pointer.(*SSAId).*;
            dim         := operands[2].value_pointer.(*SpvDim).*;
            depth       := operands[3].value_pointer.(*int).*;
            arrayed     := operands[4].value_pointer.(*int).*;
            ms          := operands[5].value_pointer.(*int).*;
            sampled     := operands[6].value_pointer.(*int).*;
            imageFormat := operands[7].value_pointer.(*SpvImageFormat).*;

            dimString := SpvDimToString(dim);
            imageFormatString := SpvImageFormatToString(imageFormat);

            print_to_builder(b, "\%% = OpTypeImage \%% % % % % % %", result, sampledType, dimString, depth, arrayed, ms, sampled, imageFormatString);

            if (operands.count == 9) {
               assert(operands[8].type == cast(*Type_Info) SpvAccessQualifier);

               accessQualifier := operands[8].value_pointer.(*SpvAccessQualifier).*;
               accessQualifierString := SpvAccessQualifierToString(accessQualifier);
               print_to_builder(b, " %", accessQualifierString);
            }

            print_to_builder(b, "\n");
         }

         case .TypeRuntimeArray; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result      := operands[0].value_pointer.(*SSAId).*;
            elementType := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeRuntimeArray \%%\n", result, elementType);
         }

         case .TypeUntypedPointerKHR; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);

            result       := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;

            storageClassString := SpvStorageClassToString(storageClass);

            print_to_builder(b, "\%% = OpTypeUntypedPointerKHR %\n", result, storageClassString);
         }

         case .TypePointer; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            result       := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;
            type         := operands[2].value_pointer.(*SSAId).*;

            storageClassString := SpvStorageClassToString(storageClass);

            print_to_builder(b, "\%% = OpTypePointer % \%%\n", result, storageClassString, type);
         }

         case .TypeForwardPointer; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);

            pointerType  := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;

            print_to_builder(b, "OpTypeForwardPointer \%% %\n", pointerType, SpvStorageClassToString(storageClass));
         }

         case .TypeFunction; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result     := operands[0].value_pointer.(*SSAId).*;
            returnType := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeFunction \%%", result, returnType);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               parameterType := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", parameterType);
            }

            print_to_builder(b, "\n");
         }

         case .TypeArray; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            result      := operands[0].value_pointer.(*SSAId).*;
            elementType := operands[1].value_pointer.(*SSAId).*;
            length      := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeArray \%% \%%\n", result, elementType, length);
         }

         case .TypeVoid; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpTypeVoid\n", result);
         }

         case .Variable; {
            assert(operands.count == 3 || operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvStorageClass);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            storageClass := operands[2].value_pointer.(*SpvStorageClass).*;

            storageClassString := SpvStorageClassToString(storageClass);

            print_to_builder(b, "\%% = OpVariable \%% %", result, resultType, storageClassString);

            if (operands.count == 4) {
               assert(operands[3].type == cast(*Type_Info) SSAId);

               initializer := operands[3].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", initializer);
            }

            print_to_builder(b, "\n");
         }

         case .UntypedVariableKHR; {
            assert(operands.count >= 3 || operands.count <= 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvStorageClass);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            storageClass := operands[2].value_pointer.(*SpvStorageClass).*;

            storageClassString := SpvStorageClassToString(storageClass);

            print_to_builder(b, "\%% = OpUntypedVariableKHR \%% %", result, resultType, storageClassString);

            if (operands.count > 3) {
               assert(operands[3].type == cast(*Type_Info) SSAId);

               dataType := operands[3].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", dataType);

               if (operands.count > 4) {
                  assert(operands[4].type == cast(*Type_Info) SSAId);

                  initializer := operands[4].value_pointer.(*SSAId).*;
                  print_to_builder(b, " \%%", initializer);
               }
            }

            print_to_builder(b, "\n");
         }

         case .ConstantComposite; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConstantComposite \%%", result, resultType);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               constituent := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", constituent);
            }

            print_to_builder(b, "\n");
         }

         case .ConstantTrue; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConstantTrue \%%\n", result, resultType);
         }

         case .ConstantFalse; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConstantFalse \%%\n", result, resultType);
         }

         case .ConstantNull; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConstantNull \%%\n", result, resultType);
         }

         case .ConstantSizeOfEXT; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            type       := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConstantSizeOfEXT \%% \%%\n", result, resultType, type);
         }

         case .DPdy; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            p          := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpDPdy \%% \%%\n", result, resultType, p);
         }

         case .DPdx; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            p          := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpDPdx \%% \%%\n", result, resultType, p);
         }

         case .Fwidth; #through;
         case .IsNan; #through;
         case .IsInf; #through;
         case .Transpose; {
            assert(operands.count == 3);
            for operands  assert(it.type == cast(*Type_Info) SSAId);
            print_to_builder(b, "\%% = Op% \%% \%%\n", operands[1].value_pointer.(*SSAId).*, op, operands[0].value_pointer.(*SSAId).*, operands[2].value_pointer.(*SSAId).*);
         }

         case .VectorTimesMatrix; {
            assert(operands.count == 4);
            for operands  assert(it.type == cast(*Type_Info) SSAId);
            print_to_builder(b, "\%% = OpVectorTimesMatrix \%% \%% \%%\n", operands[1].value_pointer.(*SSAId).*, operands[0].value_pointer.(*SSAId).*, operands[2].value_pointer.(*SSAId).*, operands[3].value_pointer.(*SSAId).*);
         }

         case .Function; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvFunctionControlMask);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType      := operands[0].value_pointer.(*SSAId).*;
            result          := operands[1].value_pointer.(*SSAId).*;
            functionControl := operands[2].value_pointer.(*SpvFunctionControlMask).*;
            functionType    := operands[3].value_pointer.(*SSAId).*;

            functionControlString := SpvFunctionControlMaskToString(functionControl);

            print_to_builder(b, "\%% = OpFunction \%% % \%%\n", result, resultType, functionControlString, functionType);
         }

         case .Label; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpLabel\n", result);
         }

         case .Return; {
            assert(operands.count == 0);
            print_to_builder(b, "OpReturn\n");
         }

         case .FunctionEnd; {
            assert(operands.count == 0);
            print_to_builder(b, "OpFunctionEnd\n");
         }

         case .CompositeConstruct; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpCompositeConstruct \%%", result, resultType);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               constituent := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", constituent);
            }

            print_to_builder(b, "\n");
         }

         case .Store; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            pointer := operands[0].value_pointer.(*SSAId).*;
            object  := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpStore \%% \%%", pointer, object);

            for 2..operands.count - 1 {
               assert(false, "not yet implemented! try the byte builder instead.");
            }

            print_to_builder(b, "\n");
         }

         case .SetMeshOutputsEXT; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            vertexCount    := operands[0].value_pointer.(*SSAId).*;
            primitiveCount := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpSetMeshOutputsEXT \%% \%%\n", vertexCount, primitiveCount);
         }

         case .ReturnValue; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            value := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpReturnValue \%%\n", value);
         }

         case .SampledImage; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            image      := operands[2].value_pointer.(*SSAId).*;
            sampler    := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpSampledImage \%% \%% \%%\n", result, resultType, image, sampler);
         }

         case .ImageSampleImplicitLod; {
            assert(operands.count >= 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            sampledImage := operands[2].value_pointer.(*SSAId).*;
            coordinate   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpImageSampleImplicitLod \%% \%% \%%", result, resultType, sampledImage, coordinate);

            if (operands.count > 4) {
               assert(false, "not yet implemented! maybe try byte builder instead.");
               assert(operands[4].type == cast(*Type_Info) SpvImageOperandsMask);

               for 5..operands.count - 1 {

               }
            }

            print_to_builder(b, "\n");
         }

         case .SelectionMerge; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvSelectionControlMask);

            mergeBlock       := operands[0].value_pointer.(*SSAId).*;
            selectionControl := operands[1].value_pointer.(*SpvSelectionControlMask).*;

            assert(selectionControl == SpvSelectionControlMask.MaskNone, "not yet implemented! maybe try byte builder.");
            print_to_builder(b, "OpSelectionMerge \%% None\n", mergeBlock);
         }

         case .BranchConditional; {
            assert(operands.count == 3 || operands.count == 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            condition  := operands[0].value_pointer.(*SSAId).*;
            trueLabel  := operands[1].value_pointer.(*SSAId).*;
            falseLabel := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpBranchConditional \%% \%% \%%", condition, trueLabel, falseLabel);

            if (operands.count == 5) {
               assert(operands[3].type == cast(*Type_Info) int);
               assert(operands[4].type == cast(*Type_Info) int);

               trueWeight  := operands[3].value_pointer.(*int).*;
               falseWeight := operands[4].value_pointer.(*int).*;

               print_to_builder(b, " % %", trueWeight, falseWeight);
            }

            print_to_builder(b, "\n");
         }

         case .Branch; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            targetLabel := operands[0].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpLabel\n", targetLabel);
         }

         case .Bitcast; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpBitcast \%% \%%\n", result, resultType, operand);
         }

         case .ConvertUToF; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConvertUToF \%% \%%\n", result, resultType, operand);
         }

         case .Load; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            pointer    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpLoad \%% \%%", result, resultType, pointer);

            if (operands.count > 3) {
               assert(operands[3].type == cast(*Type_Info) SpvMemoryAccessMask);

               memoryOperand := operands[3].value_pointer.(*SpvMemoryAccessMask).*;

               assert(memoryOperand == .AlignedMask, "not yet implemented! try byte builder instead.");
               align := operands[4].value_pointer.(*int).*;

               print_to_builder(b, " Aligned %", align);
            }

            print_to_builder(b, "\n");
         }

         case .UntypedAccessChainKHR; {
            assert(operands.count >= 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            baseType   := operands[2].value_pointer.(*SSAId).*;
            base       := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpUntypedAccessChainKHR \%% \%% \%%", result, resultType, baseType, base);

            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               index := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", index);
            }

            print_to_builder(b, "\n");
         }

         case .AccessChain; {
            assert(operands.count >= 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            base       := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpAccessChain \%% \%%", result, resultType, base);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               index := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", index);
            }

            print_to_builder(b, "\n");
         }

         case .VectorShuffle; {
            assert(operands.count >= 6);
            for 0..3  assert(operands[it].type == cast(*Type_Info) SSAId);

            print_to_builder(b, "\%% = OpVectorShuffle \%% \%% \%%", operands[1].value_pointer.(*SSAId).*, operands[0].value_pointer.(*SSAId).*, operands[2].value_pointer.(*SSAId).*, operands[3].value_pointer.(*SSAId).*);
            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);
               print_to_builder(b, " %", operands[it].value_pointer.(*int).*);
            }
            print_to_builder(b, "\n");
         }

         case .CompositeExtract; {
            assert(operands.count >= 4, "count: %, %", operands.count, operands);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            composite  := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpCompositeExtract \%% \%%", result, resultType, composite);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);

               index := operands[it].value_pointer.(*int).*;
               print_to_builder(b, " %", index);
            }

            print_to_builder(b, "\n");
         }

         case .FAdd; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFAdd \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .FSub; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFSub \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .IAdd; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpIAdd \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .ISub; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpISub \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .IMul; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpIMul \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .FDiv; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFDiv \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .FMul; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFMul \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .SLessThan; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpSLessThan \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .ULessThan; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpULessThan \%% \%% \%%\n", result, resultType, operand1, operand2);
         }

         case .FConvert; #through;
         case .SConvert; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = Op% \%% \%%\n", result, op, resultType, operand);
         }

         case .UConvert; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpUConvert \%% \%%\n", result, resultType, operand);
         }

         case .DemoteToHelperInvocation; {
            assert(operands.count == 0);
            print_to_builder(b, "OpDemoteToHelperInvocation\n");
         }

         // result type, result, then ids and image operand masks
         case .ImageGather; #through;
         case .ImageSampleDrefImplicitLod; #through;
         case .ImageSampleDrefExplicitLod; #through;
         case .ImageFetch; #through;
         case .ImageRead; #through;
         case .ImageQuerySizeLod; #through;
         case .ImageQueryLevels; #through;
         case .ImageQuerySamples; #through;
         case .ImageQuerySize; {
            print_to_builder(b, "\%% = Op% \%%", operands[1].value_pointer.(*SSAId).*, op, operands[0].value_pointer.(*SSAId).*);
            for 2..operands.count - 1 {
               if (operands[it].type == cast(*Type_Info) SpvImageOperandsMask) print_to_builder(b, " %", cast(u32) operands[it].value_pointer.(*SpvImageOperandsMask).*);
               else print_to_builder(b, " \%%", operands[it].value_pointer.(*SSAId).*);
            }
            print_to_builder(b, "\n");
         }

         case .ControlBarrier; {
            assert(operands.count == 3);
            for operands  assert(it.type == cast(*Type_Info) SSAId);
            print_to_builder(b, "OpControlBarrier \%% \%% \%%\n", operands[0].value_pointer.(*SSAId).*, operands[1].value_pointer.(*SSAId).*, operands[2].value_pointer.(*SSAId).*);
         }

         // pointer, scope, semantics, value. no result
         case .AtomicStore; {
            assert(operands.count == 4);
            for operands  assert(it.type == cast(*Type_Info) SSAId);
            print_to_builder(b, "OpAtomicStore \%% \%% \%% \%%\n", operands[0].value_pointer.(*SSAId).*, operands[1].value_pointer.(*SSAId).*, operands[2].value_pointer.(*SSAId).*, operands[3].value_pointer.(*SSAId).*);
         }

         // result type, result, then the operands, all ids
         case .AtomicIAdd; #through;
         case .AtomicSMin; #through;
         case .AtomicUMin; #through;
         case .AtomicSMax; #through;
         case .AtomicUMax; #through;
         case .AtomicAnd; #through;
         case .AtomicOr; #through;
         case .AtomicXor; #through;
         case .AtomicExchange; #through;
         case .AtomicLoad; #through;
         case .AtomicFAddEXT; #through;
         case .AtomicFMinEXT; #through;
         case .AtomicFMaxEXT; #through;
         case .AtomicCompareExchange; {
            assert(operands.count >= 3);
            for operands  assert(it.type == cast(*Type_Info) SSAId);

            print_to_builder(b, "\%% = Op% \%%", operands[1].value_pointer.(*SSAId).*, op, operands[0].value_pointer.(*SSAId).*);
            for 2..operands.count - 1  print_to_builder(b, " \%%", operands[it].value_pointer.(*SSAId).*);
            print_to_builder(b, "\n");
         }

         // selector, default, then pairs of (literal, label). a literal is u32 or u64 depending on the width of the selector.
         case .Switch; {
            assert(operands.count >= 2 && operands.count % 2 == 0);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            selector     := operands[0].value_pointer.(*SSAId).*;
            defaultLabel := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpSwitch \%% \%%", selector, defaultLabel);

            for i: 0..(operands.count - 2) / 2 - 1 {
               literal := operands[2 + i * 2];
               label   := operands[2 + i * 2 + 1];
               assert(literal.type == cast(*Type_Info) u32 || literal.type == cast(*Type_Info) u64);
               assert(label.type == cast(*Type_Info) SSAId);

               print_to_builder(b, " % \%%", literal, label.value_pointer.(*SSAId).*);
            }

            print_to_builder(b, "\n");
         }

         case .Select; {
            assert(operands.count == 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);
            assert(operands[4].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            condition  := operands[2].value_pointer.(*SSAId).*;
            object1    := operands[3].value_pointer.(*SSAId).*;
            object2    := operands[4].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpSelect \%% \%% \%% \%%\n", result, resultType, condition, object1, object2);
         }

         case .LoopMerge; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvLoopControlMask);

            mergeBlock     := operands[0].value_pointer.(*SSAId).*;
            continueTarget := operands[1].value_pointer.(*SSAId).*;
            loopControl    := operands[2].value_pointer.(*SpvLoopControlMask).*;

            assert(loopControl == .MaskNone, "try byte builder instead!");
            print_to_builder(b, "OpLoopMerge \%% \%% None", mergeBlock, continueTarget);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int); // all parameters are u32

               parameter := operands[it].value_pointer.(*int).*;
               print_to_builder(b, " %", parameter);
            }

            print_to_builder(b, "\n");
         }

         case .ConvertPtrToU; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            pointer    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConvertPtrToU \%% \%%\n", result, resultType, pointer);
         }

         case .ConvertUToPtr; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            value      := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpConvertUToPtr \%% \%%\n", result, resultType, value);
         }

         case .MatrixTimesMatrix; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            left       := operands[2].value_pointer.(*SSAId).*;
            right      := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpMatrixTimesMatrix \%% \%% \%%\n", result, resultType, left, right);
         }

         case .MatrixTimesVector; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            matrix     := operands[2].value_pointer.(*SSAId).*;
            vector     := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpMatrixTimesVector \%% \%% \%%\n", result, resultType, matrix, vector);
         }

         case .Dot; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            vector1    := operands[2].value_pointer.(*SSAId).*;
            vector2    := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpDot \%% \%% \%%\n", result, resultType, vector1, vector2);
         }

         case .FunctionCall; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            function   := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFunctionCall \%% \%%", result, resultType, function);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               argument := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", argument);
            }

            print_to_builder(b, "\n");
         }

         case .FunctionParameter; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFunctionParameter \%% \%%\n", result, resultType);
         }

         case .FNegate; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpFNegate \%% \%%\n", result, resultType, operand);
         }

         case .SNegate; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpSNegate \%% \%%\n", result, resultType, operand);
         }

         case .CopyLogical; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = OpCopyLogical \%% \%%\n", result, resultType, operand);
         }

         case .ExtInst; {
            assert(operands.count >= 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) GLSLstd450 || operands[3].type == cast(*Type_Info) u32); // GLSLstd450, or the number of the instruction of another set (DebugPrintf)

            resultType  := operands[0].value_pointer.(*SSAId).*;
            result      := operands[1].value_pointer.(*SSAId).*;
            set         := operands[2].value_pointer.(*SSAId).*;
            instruction := operands[3].value_pointer.(*u32).*;

            print_to_builder(b, "\%% = OpExtInst \%% \%% %", result, resultType, set, instruction);

            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               print_to_builder(b, " \%%", operand);
            }

            print_to_builder(b, "\n");
         }

         case .TraceRayKHR; {
            assert(operands.count == 11);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);
            assert(operands[4].type == cast(*Type_Info) SSAId);
            assert(operands[5].type == cast(*Type_Info) SSAId);
            assert(operands[6].type == cast(*Type_Info) SSAId);
            assert(operands[7].type == cast(*Type_Info) SSAId);
            assert(operands[8].type == cast(*Type_Info) SSAId);
            assert(operands[9].type == cast(*Type_Info) SSAId);
            assert(operands[10].type == cast(*Type_Info) SSAId);

            tlas           := operands[0].value_pointer.(*SSAId).*;
            rayFlags       := operands[1].value_pointer.(*SSAId).*;
            cullMask       := operands[2].value_pointer.(*SSAId).*;
            sbtOffset      := operands[3].value_pointer.(*SSAId).*;
            sbtStride      := operands[4].value_pointer.(*SSAId).*;
            missIndex      := operands[5].value_pointer.(*SSAId).*;
            rayOrigin      := operands[6].value_pointer.(*SSAId).*;
            rayTMin        := operands[7].value_pointer.(*SSAId).*;
            rayDirection   := operands[8].value_pointer.(*SSAId).*;
            rayTMax        := operands[9].value_pointer.(*SSAId).*;
            payload        := operands[10].value_pointer.(*SSAId).*;

            print_to_builder(b, "OpTraceRayKHR \%% \%% \%% \%% \%% \%% \%% \%% \%% \%% \%%\n", tlas, rayFlags, cullMask, sbtOffset, sbtStride, missIndex, rayOrigin, rayTMin, rayDirection, rayTMax, payload);
         }

         case .SDiv; #through;
         case .UDiv; #through;
         case .SRem; #through;
         case .UMod; #through;
         case .FRem; #through;
         case .BitwiseAnd; #through;
         case .BitwiseOr; #through;
         case .BitwiseXor; #through;
         case .ShiftLeftLogical; #through;
         case .ShiftRightLogical; #through;
         case .ShiftRightArithmetic; #through;
         case .SGreaterThan; #through;
         case .SLessThanEqual; #through;
         case .SGreaterThanEqual; #through;
         case .UGreaterThan; #through;
         case .ULessThanEqual; #through;
         case .UGreaterThanEqual; #through;
         case .IEqual; #through;
         case .INotEqual; #through;
         case .FOrdLessThan; #through;
         case .FOrdGreaterThan; #through;
         case .FOrdLessThanEqual; #through;
         case .FOrdGreaterThanEqual; #through;
         case .FOrdEqual; #through;
         case .FUnordNotEqual; #through;
         case .LogicalEqual; #through;
         case .LogicalNotEqual; #through;
         case .LogicalAnd; #through;
         case .VectorTimesScalar; #through;
         case .LogicalOr; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = Op% \%% \%% \%%\n", result, op, resultType, operand1, operand2);
         }

         case .LogicalNot; #through;
         case .Not; #through;
         case .ConvertFToS; #through;
         case .ConvertFToU; #through;
         case .ConvertSToF; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            print_to_builder(b, "\%% = Op% \%% \%%\n", result, op, resultType, operand);
         }

         // the instructions whose operands are ids and one word literals (enums, u32), see OperandWord
         case .BitCount; #through;
         case .TypeRayQueryKHR; #through;
         case .ConvertUToAccelerationStructureKHR; #through;
         case .RayQueryInitializeKHR; #through;
         case .RayQueryTerminateKHR; #through;
         case .RayQueryGenerateIntersectionKHR; #through;
         case .RayQueryConfirmIntersectionKHR; #through;
         case .RayQueryProceedKHR; #through;
         case .RayQueryGetIntersectionTypeKHR; #through;
         case .RayQueryGetRayTMinKHR; #through;
         case .RayQueryGetRayFlagsKHR; #through;
         case .RayQueryGetIntersectionTKHR; #through;
         case .RayQueryGetIntersectionInstanceCustomIndexKHR; #through;
         case .RayQueryGetIntersectionInstanceIdKHR; #through;
         case .RayQueryGetIntersectionGeometryIndexKHR; #through;
         case .RayQueryGetIntersectionPrimitiveIndexKHR; #through;
         case .RayQueryGetIntersectionBarycentricsKHR; #through;
         case .RayQueryGetIntersectionFrontFaceKHR; #through;
         case .RayQueryGetIntersectionObjectRayDirectionKHR; #through;
         case .RayQueryGetIntersectionObjectRayOriginKHR; #through;
         case .RayQueryGetWorldRayDirectionKHR; #through;
         case .RayQueryGetWorldRayOriginKHR; #through;
         case .RayQueryGetIntersectionObjectToWorldKHR; #through;
         case .RayQueryGetIntersectionWorldToObjectKHR; #through;
         case .RayQueryGetIntersectionTriangleVertexPositionsKHR; #through;
         case .IgnoreIntersectionKHR; #through;
         case .TerminateRayKHR; #through;
         case .ReportIntersectionKHR; #through;
         case .ExecuteCallableKHR; #through;
         case .EmitMeshTasksEXT; #through;
         case .TypeHitObjectEXT; #through;
         case .HitObjectTraceRayEXT; #through;
         case .HitObjectTraceReorderExecuteEXT; #through;
         case .HitObjectRecordFromQueryEXT; #through;
         case .HitObjectRecordMissEXT; #through;
         case .HitObjectRecordEmptyEXT; #through;
         case .HitObjectExecuteShaderEXT; #through;
         case .HitObjectReorderExecuteShaderEXT; #through;
         case .HitObjectGetAttributesEXT; #through;
         case .HitObjectSetShaderBindingTableRecordIndexEXT; #through;
         case .HitObjectIsEmptyEXT; #through;
         case .HitObjectIsHitEXT; #through;
         case .HitObjectIsMissEXT; #through;
         case .HitObjectGetRayTMinEXT; #through;
         case .HitObjectGetRayTMaxEXT; #through;
         case .HitObjectGetRayFlagsEXT; #through;
         case .HitObjectGetWorldRayOriginEXT; #through;
         case .HitObjectGetWorldRayDirectionEXT; #through;
         case .HitObjectGetObjectRayOriginEXT; #through;
         case .HitObjectGetObjectRayDirectionEXT; #through;
         case .HitObjectGetObjectToWorldEXT; #through;
         case .HitObjectGetWorldToObjectEXT; #through;
         case .HitObjectGetIntersectionTriangleVertexPositionsEXT; #through;
         case .ReadClockKHR; #through;
         case .HitObjectGetInstanceCustomIndexEXT; #through;
         case .HitObjectGetInstanceIdEXT; #through;
         case .HitObjectGetGeometryIndexEXT; #through;
         case .HitObjectGetPrimitiveIndexEXT; #through;
         case .HitObjectGetHitKindEXT; #through;
         case .HitObjectGetShaderBindingTableRecordIndexEXT; #through;
         case .HitObjectGetShaderRecordBufferHandleEXT; #through;
         case .ReorderThreadWithHintEXT; #through;
         case .ReorderThreadWithHitObjectEXT; #through;
         case .GroupNonUniformElect; #through;
         case .GroupNonUniformAll; #through;
         case .GroupNonUniformAny; #through;
         case .GroupNonUniformAllEqual; #through;
         case .GroupNonUniformBroadcast; #through;
         case .GroupNonUniformBroadcastFirst; #through;
         case .GroupNonUniformBallot; #through;
         case .GroupNonUniformInverseBallot; #through;
         case .GroupNonUniformBallotBitExtract; #through;
         case .GroupNonUniformBallotBitCount; #through;
         case .GroupNonUniformBallotFindLSB; #through;
         case .GroupNonUniformBallotFindMSB; #through;
         case .GroupNonUniformIAdd; #through;
         case .GroupNonUniformFAdd; #through;
         case .GroupNonUniformIMul; #through;
         case .GroupNonUniformFMul; #through;
         case .GroupNonUniformSMin; #through;
         case .GroupNonUniformUMin; #through;
         case .GroupNonUniformFMin; #through;
         case .GroupNonUniformSMax; #through;
         case .GroupNonUniformUMax; #through;
         case .GroupNonUniformFMax; #through;
         case .GroupNonUniformBitwiseAnd; #through;
         case .GroupNonUniformBitwiseOr; #through;
         case .GroupNonUniformBitwiseXor; #through;
         case .GroupNonUniformLogicalAnd; #through;
         case .GroupNonUniformLogicalOr; #through;
         case .GroupNonUniformLogicalXor; #through;
         case .GroupNonUniformShuffle; #through;
         case .GroupNonUniformShuffleXor; #through;
         case .GroupNonUniformShuffleUp; #through;
         case .GroupNonUniformShuffleDown; #through;
         case .BitReverse; {
            hasResult, hasResultType: bool;
            SpvHasResultAndType(op, *hasResult, *hasResultType);

            first := 0;
            if (hasResultType) {
               print_to_builder(b, "\%% = Op% \%%", operands[1].value_pointer.(*SSAId).*, op, operands[0].value_pointer.(*SSAId).*);
               first = 2;
            } else if (hasResult) {
               print_to_builder(b, "\%% = Op%", operands[0].value_pointer.(*SSAId).*, op);
               first = 1;
            } else {
               print_to_builder(b, "Op%", op);
            }

            for first..operands.count - 1 {
               if (operands[it].type == cast(*Type_Info) SSAId) print_to_builder(b, " \%%", operands[it].value_pointer.(*SSAId).*);
               else print_to_builder(b, " %", OperandWord(operands[it]));
            }
            print_to_builder(b, "\n");
         }

         case; assert(false, "not yet implemented! op: %", op);
      }
   } else #if SPIRV_BUILDER_TYPE == .Byte {
      if op == {
         case .Capability; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SpvCapability);

            capability := operands[0].value_pointer.(*SpvCapability).*;
            array_add(b, OpWordCount(op, operands.count), cast(u32) capability);
         }

         case .Extension; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) string);

            extension := operands[0].value_pointer.(*string).*;

            buffer := ToSpirvString(extension);
            operandCount := buffer.count;

            array_add(b, OpWordCount(op, operandCount));
            array_add(b, .. buffer);
         }

         case .ExtInstImport; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) string);

            result := operands[0].value_pointer.(*SSAId).*;
            import := operands[1].value_pointer.(*string).*;

            buffer := ToSpirvString(import);

            operandCount := operands.count - 1 + buffer.count; // -1 for double coounting the first word of "import"

            array_add(b, OpWordCount(op, operandCount), cast(u32) result);
            array_add(b, .. buffer);
         }

         case .String; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) string);

            result := operands[0].value_pointer.(*SSAId).*;
            text := operands[1].value_pointer.(*string).*;
            buffer := ToSpirvString(text);

            array_add(b, OpWordCount(op, 1 + buffer.count), cast(u32) result);
            array_add(b, .. buffer);
         }

         case .MemoryModel; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SpvAddressingModel);
            assert(operands[1].type == cast(*Type_Info) SpvMemoryModel);

            addressingModel := operands[0].value_pointer.(*SpvAddressingModel).*;
            memoryModel     := operands[1].value_pointer.(*SpvMemoryModel).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) addressingModel, cast(u32) memoryModel);
         }

         case .EntryPoint; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SpvExecutionModel);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) string);

            executionModel := operands[0].value_pointer.(*SpvExecutionModel).*;
            entryPoint     := operands[1].value_pointer.(*SSAId).*;
            name           := operands[2].value_pointer.(*string).*;

            buffer := ToSpirvString(name);

            operandCount := operands.count - 1 + buffer.count; // -1 for double coounting the first word of "name"

            array_add(b, OpWordCount(op, operandCount), cast(u32) executionModel, cast(u32) entryPoint);
            array_add(b, .. buffer);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx operand);
            }
         }

         case .ExecutionModeId; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvExecutionMode);

            entryPoint    := operands[0].value_pointer.(*SSAId).*;
            executionMode := operands[1].value_pointer.(*SpvExecutionMode).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) entryPoint, cast(u32) executionMode);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx operand);
            }
         }

         case .ExecutionMode; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvExecutionMode);

            entryPoint    := operands[0].value_pointer.(*SSAId).*;
            executionMode := operands[1].value_pointer.(*SpvExecutionMode).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) entryPoint, cast(u32) executionMode);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);

               operand := operands[it].value_pointer.(*int).*;
               array_add(b, xx operand);
            }
         }

         case .Decorate; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvDecoration);

            target     := operands[0].value_pointer.(*SSAId).*;
            decoration := operands[1].value_pointer.(*SpvDecoration).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) target, cast(u32) decoration);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int || operands[it].type == cast(*Type_Info) SpvBuiltIn);

               if (operands[it].type == cast(*Type_Info) int) {
                  operand := operands[it].value_pointer.(*int).*;
                  array_add(b, xx operand);
               } else if (operands[it].type == cast(*Type_Info) SpvBuiltIn) {
                  operand := operands[it].value_pointer.(*SpvBuiltIn).*;
                  array_add(b, xx operand);
               }
            }
         }

         case .MemberDecorate; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);
            assert(operands[2].type == cast(*Type_Info) SpvDecoration);

            structType := operands[0].value_pointer.(*SSAId).*;
            member     := operands[1].value_pointer.(*int).*;
            decoration := operands[2].value_pointer.(*SpvDecoration).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) structType, cast(u32) member, cast(u32) decoration);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SpvBuiltIn || operands[it].type == cast(*Type_Info) int);

               if (operands[it].type == cast(*Type_Info) SpvBuiltIn) {
                  builtin := operands[it].value_pointer.(*SpvBuiltIn).*;
                  array_add(b, xx builtin);
               } else if (operands[it].type == cast(*Type_Info) int) {
                  operand := operands[it].value_pointer.(*int).*;
                  array_add(b, xx operand);
               }
            }
         }

         case .DecorateId; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvDecoration);

            target     := operands[0].value_pointer.(*SSAId).*;
            decoration := operands[1].value_pointer.(*SpvDecoration).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) target, cast(u32) decoration);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               ssaId := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx ssaId);
            }
         }

         case .Constant; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type.type == .INTEGER || operands[2].type.type == .FLOAT);
            assert(operands[2].type.runtime_size == 4 || operands[2].type.runtime_size == 8, "not yet implemented! size: %", operands[2].type.runtime_size);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            value      := operands[2];

            operandCount := operands.count + ifx value.type.runtime_size > 4 then 1 else 0;
            array_add(b, OpWordCount(op, operandCount), cast(u32) resultType, cast(u32) result);

            // for 16 or 8 bits i need to sign extend or just extend to 32 bits
            if (value.type.runtime_size == 4) {
               array_add(b, value.value_pointer.(*u32).*);
            } else if (value.type.runtime_size == 8) {
               array_add(b, xx (value.value_pointer.(*u64).* & 0xFFFFFFFF));
               array_add(b, xx (value.value_pointer.(*u64).* >> 32));
            } else {
               assert(false);
            }
         }

         case .TypeInt; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);
            assert(operands[2].type == cast(*Type_Info) int);

            result     := operands[0].value_pointer.(*SSAId).*;
            width      := operands[1].value_pointer.(*int).*;
            signedness := operands[2].value_pointer.(*int).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) width, cast(u32) signedness);
         }

         case .TypeFloat; {
            assert(operands.count == 2 || operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) int);

            result     := operands[0].value_pointer.(*SSAId).*;
            width      := operands[1].value_pointer.(*int).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) width);

            if (operands.count == 3) {
               assert(operands[2].type == cast(*Type_Info) SpvFPEncoding);

               encoding := operands[1].value_pointer.(*SpvFPEncoding).*;
               array_add(b, xx encoding);
            }
         }

         case .TypeVector; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) int);

            result         := operands[0].value_pointer.(*SSAId).*;
            componentType  := operands[1].value_pointer.(*SSAId).*;
            componentCount := operands[2].value_pointer.(*int).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) componentType, cast(u32) componentCount);
         }

         case .TypeMatrix; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) int);

            result      := operands[0].value_pointer.(*SSAId).*;
            columnType  := operands[1].value_pointer.(*SSAId).*;
            columnCount := operands[2].value_pointer.(*int).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) columnType, cast(u32) columnCount);
         }

         case .TypeBool; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);
         }

         case .TypeStruct; {
            // spirv specs: "It is valid for the structure to have no members"
            assert(operands.count >= 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);

            for 1..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               memberType := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx memberType);
            }
         }

         case .TypeSampledImage; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result    := operands[0].value_pointer.(*SSAId).*;
            imageType := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) imageType);
         }

         case .TypeSampler; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);
         }

         case .TypeImage; {
            assert(operands.count == 8 || operands.count == 9);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvDim);
            assert(operands[3].type == cast(*Type_Info) int);
            assert(operands[4].type == cast(*Type_Info) int);
            assert(operands[5].type == cast(*Type_Info) int);
            assert(operands[6].type == cast(*Type_Info) int);
            assert(operands[7].type == cast(*Type_Info) SpvImageFormat);

            result      := operands[0].value_pointer.(*SSAId).*;
            sampledType := operands[1].value_pointer.(*SSAId).*;
            dim         := operands[2].value_pointer.(*SpvDim).*;
            depth       := operands[3].value_pointer.(*int).*;
            arrayed     := operands[4].value_pointer.(*int).*;
            ms          := operands[5].value_pointer.(*int).*;
            sampled     := operands[6].value_pointer.(*int).*;
            imageFormat := operands[7].value_pointer.(*SpvImageFormat).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) sampledType, cast(u32) dim, cast(u32) depth, cast(u32) arrayed, cast(u32) ms, cast(u32) sampled, cast(u32) imageFormat);

            if (operands.count == 9) {
               assert(operands[8].type == cast(*Type_Info) SpvAccessQualifier);

               accessQualifier := operands[8].value_pointer.(*SpvAccessQualifier).*;
               array_add(b, xx accessQualifier);
            }
         }

         case .TypeRuntimeArray; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result      := operands[0].value_pointer.(*SSAId).*;
            elementType := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) elementType);
         }

         case .TypeUntypedPointerKHR; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);

            result       := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) storageClass);
         }

         case .TypePointer; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            result       := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;
            type         := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) storageClass, cast(u32) type);
         }

         case .TypeForwardPointer; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvStorageClass);

            pointerType  := operands[0].value_pointer.(*SSAId).*;
            storageClass := operands[1].value_pointer.(*SpvStorageClass).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) pointerType, cast(u32) storageClass);
         }

         case .TypeFunction; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            result     := operands[0].value_pointer.(*SSAId).*;
            returnType := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) returnType);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               parameterType := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx parameterType);
            }
         }

         case .TypeArray; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            result      := operands[0].value_pointer.(*SSAId).*;
            elementType := operands[1].value_pointer.(*SSAId).*;
            length      := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result, cast(u32) elementType, cast(u32) length);
         }

         case .TypeVoid; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);
         }

         case .Variable; {
            assert(operands.count == 3 || operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvStorageClass);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            storageClass := operands[2].value_pointer.(*SpvStorageClass).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) storageClass);

            if (operands.count == 4) {
               assert(operands[3].type == cast(*Type_Info) SSAId);

               initializer := operands[3].value_pointer.(*SSAId).*;
               array_add(b, xx initializer);
            }
         }

         case .UntypedVariableKHR; {
            assert(operands.count >= 3 || operands.count <= 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvStorageClass);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            storageClass := operands[2].value_pointer.(*SpvStorageClass).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) storageClass);

            if (operands.count > 3) {
               assert(operands[3].type == cast(*Type_Info) SSAId);

               dataType := operands[3].value_pointer.(*SSAId).*;
               array_add(b, xx dataType);

               if (operands.count > 4) {
                  assert(operands[4].type == cast(*Type_Info) SSAId);

                  initializer := operands[4].value_pointer.(*SSAId).*;
                  array_add(b, xx initializer);
               }
            }
         }

         case .ConstantComposite; {
            assert(operands.count >= 3, "count: %", operands.count);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               constituent := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx constituent);
            }
         }

         case .ConstantTrue; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result);
         }

         case .ConstantFalse; #through;
         case .ConstantNull; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result);
         }

         case .ConstantSizeOfEXT; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            type       := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) type);
         }

         case .Fwidth; #through;
         case .IsNan; #through;
         case .IsInf; #through;
         case .Transpose; #through;
         case .DPdy; #through;
         case .DPdx; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            p          := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) p);
         }

         case .Function; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvFunctionControlMask);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType      := operands[0].value_pointer.(*SSAId).*;
            result          := operands[1].value_pointer.(*SSAId).*;
            functionControl := operands[2].value_pointer.(*SpvFunctionControlMask).*;
            functionType    := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) functionControl, cast(u32) functionType);
         }

         case .Label; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);
         }

         case .Return; {
            assert(operands.count == 0);
            array_add(b, OpWordCount(op, operands.count));
         }

         case .FunctionEnd; {
            assert(operands.count == 0);
            array_add(b, OpWordCount(op, operands.count));
         }

         case .CompositeConstruct; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result);

            for 2..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               constituent := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx constituent);
            }
         }

         case .Store; {
            assert(operands.count >= 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            pointer := operands[0].value_pointer.(*SSAId).*;
            object  := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) pointer, cast(u32) object);

            if (operands.count > 2) {
               assert(operands[2].type == cast(*Type_Info) SpvMemoryAccessMask);

               mask := operands[2].value_pointer.(*SpvMemoryAccessMask).*;
               array_add(b, xx mask);

               // only Aligned has extra arguments and it should be u32
               if (operands.count > 3) {
                  assert(operands.count == 4); // no more operands
                  assert(mask & .AlignedMask != 0);
                  assert(operands[3].type == cast(*Type_Info) int);

                  operand := operands[3].value_pointer.(*int).*;
                  array_add(b, xx operand);
               }
            }
         }

         case .SetMeshOutputsEXT; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            vertexCount    := operands[0].value_pointer.(*SSAId).*;
            primitiveCount := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) vertexCount, cast(u32) primitiveCount);
         }

         case .ReturnValue; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            value := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) value);
         }

         case .SampledImage; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            image      := operands[2].value_pointer.(*SSAId).*;
            sampler    := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) image, cast(u32) sampler);
         }

         case .ImageSampleImplicitLod; {
            assert(operands.count >= 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            sampledImage := operands[2].value_pointer.(*SSAId).*;
            coordinate   := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) sampledImage, cast(u32) coordinate);

            if (operands.count > 4) {
               assert(operands[4].type == cast(*Type_Info) SpvImageOperandsMask);

               mask := operands[4].value_pointer.(*SpvImageOperandsMask).*;
               array_add(b, xx mask);

               // specs mandates that parameters to memory operands are all 32 bit whether it is float or integer
               // it has to be 32 bit.
               for 5..operands.count - 1 {
                  // an id (Bias)
                  if (operands[it].type == cast(*Type_Info) SSAId) {
                     array_add(b, cast(u32) operands[it].value_pointer.(*SSAId).*);
                     continue;
                  }

                  assert(operands[it].type.type == .INTEGER || operands[it].type.type == .FLOAT);

                  assert(operands[it].type.runtime_size == 4 || operands[it].type.runtime_size == 8, "not yet implemented! you need to do signed/unsigned extend. and if you were to do that then also handle endianess so it also works with big endian.");

                  // if your machine is big endian this wont work.
                  operand := operands[it].value_pointer.(*u32).*;
                  array_add(b, operand);
               }
            }
         }

         case .ImageSampleExplicitLod; {
            assert(operands.count >= 6);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);
            assert(operands[4].type == cast(*Type_Info) SpvImageOperandsMask);
            assert(operands[5].type == cast(*Type_Info) SSAId);

            resultType   := operands[0].value_pointer.(*SSAId).*;
            result       := operands[1].value_pointer.(*SSAId).*;
            sampledImage := operands[2].value_pointer.(*SSAId).*;
            coordinate   := operands[3].value_pointer.(*SSAId).*;
            mask         := operands[4].value_pointer.(*SpvImageOperandsMask).*;
            imageOperand := operands[5].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) sampledImage, cast(u32) coordinate, cast(u32) mask, cast(u32) imageOperand);

            for 6..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx operand);
            }
         }

         case .SelectionMerge; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SpvSelectionControlMask);

            mergeBlock       := operands[0].value_pointer.(*SSAId).*;
            selectionControl := operands[1].value_pointer.(*SpvSelectionControlMask).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) mergeBlock, cast(u32) selectionControl);
         }

         case .BranchConditional; {
            assert(operands.count == 3 || operands.count == 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            condition  := operands[0].value_pointer.(*SSAId).*;
            trueLabel  := operands[1].value_pointer.(*SSAId).*;
            falseLabel := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) condition, cast(u32) trueLabel, cast(u32) falseLabel);

            if (operands.count == 5) {
               assert(operands[3].type == cast(*Type_Info) int);
               assert(operands[4].type == cast(*Type_Info) int);

               trueWeight  := operands[3].value_pointer.(*int).*;
               falseWeight := operands[4].value_pointer.(*int).*;

               array_add(b, cast(u32) trueWeight, cast(u32) falseWeight);
            }
         }

         case .Branch; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            targetLabel := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) targetLabel);
         }

         case .Bitcast; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .ConvertUToF; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .Load; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            pointer    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) pointer);

            if (operands.count > 3) {
               assert(operands[3].type == cast(*Type_Info) SpvMemoryAccessMask);

               mask := operands[3].value_pointer.(*SpvMemoryAccessMask).*;
               array_add(b, xx mask);

               // only Aligned has extra arguments and it should be u32
               if (operands.count > 4) {
                  assert(operands.count == 5); // no more operands
                  assert(mask & .AlignedMask != 0);
                  assert(operands[4].type == cast(*Type_Info) int);

                  operand := operands[4].value_pointer.(*int).*;
                  array_add(b, xx operand);
               }
            }
         }

         case .UntypedAccessChainKHR; {
            assert(operands.count >= 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            baseType   := operands[2].value_pointer.(*SSAId).*;
            base       := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) baseType, cast(u32) base);

            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               index := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx index);
            }
         }

         case .AccessChain; {
            assert(operands.count >= 4, "count: %, %", operands.count, operands);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            base       := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) base);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               index := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx index);
            }
         }

         case .VectorShuffle; {
            assert(operands.count >= 6);
            array_add(b, OpWordCount(op, operands.count));
            for 0..3 {
               assert(operands[it].type == cast(*Type_Info) SSAId);
               array_add(b, cast(u32) operands[it].value_pointer.(*SSAId).*);
            }
            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);
               array_add(b, xx operands[it].value_pointer.(*int).*);
            }
         }

         case .CompositeExtract; {
            assert(operands.count >= 4, "count: %, %", operands.count, operands);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            composite  := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) composite);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int);

               index := operands[it].value_pointer.(*int).*;
               array_add(b, xx index);
            }
         }

         case .FDiv; #through;
         case .FMul; #through;
         case .FAdd; #through;
         case .FSub; #through;
         case .IAdd; #through;
         case .ISub; #through;
         case .IMul; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand1, cast(u32) operand2);
         }

         case .SLessThan; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand1, cast(u32) operand2);
         }

         case .ULessThan; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand1, cast(u32) operand2);
         }

         case .FConvert; #through;
         case .SConvert; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .UConvert; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .ConvertSToF; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         // ids, and the image operands mask before the image operands
         case .ImageGather; #through;
         case .ImageSampleDrefImplicitLod; #through;
         case .ImageSampleDrefExplicitLod; #through;
         case .ImageFetch; #through;
         case .ImageRead; #through;
         case .ImageQuerySizeLod; #through;
         case .ImageQueryLevels; #through;
         case .ImageQuerySamples; #through;
         case .ImageQuerySize; {
            array_add(b, OpWordCount(op, operands.count));
            for operands {
               if (it.type == cast(*Type_Info) SpvImageOperandsMask) {
                  array_add(b, cast(u32) it.value_pointer.(*SpvImageOperandsMask).*);
               } else {
                  assert(it.type == cast(*Type_Info) SSAId);
                  array_add(b, cast(u32) it.value_pointer.(*SSAId).*);
               }
            }
         }

         // all the operands are ids
         case .DemoteToHelperInvocation; #through;
         case .ControlBarrier; #through;
         case .AtomicStore; #through;
         case .AtomicIAdd; #through;
         case .AtomicSMin; #through;
         case .AtomicUMin; #through;
         case .AtomicSMax; #through;
         case .AtomicUMax; #through;
         case .AtomicAnd; #through;
         case .AtomicOr; #through;
         case .AtomicXor; #through;
         case .AtomicExchange; #through;
         case .AtomicLoad; #through;
         case .AtomicFAddEXT; #through;
         case .AtomicFMinEXT; #through;
         case .AtomicFMaxEXT; #through;
         case .AtomicCompareExchange; {
            array_add(b, OpWordCount(op, operands.count));
            for operands {
               assert(it.type == cast(*Type_Info) SSAId);
               array_add(b, cast(u32) it.value_pointer.(*SSAId).*);
            }
         }

         // selector, default, then pairs of (literal, label). a literal is u32 or u64 depending on the width of the selector.
         case .Switch; {
            assert(operands.count >= 2 && operands.count % 2 == 0);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            selector     := operands[0].value_pointer.(*SSAId).*;
            defaultLabel := operands[1].value_pointer.(*SSAId).*;

            wordCount := 2;
            for i: 0..(operands.count - 2) / 2 - 1 {
               literal := operands[2 + i * 2];
               assert(literal.type == cast(*Type_Info) u32 || literal.type == cast(*Type_Info) u64);
               wordCount += ifx literal.type == cast(*Type_Info) u64 then 3 else 2;
            }

            array_add(b, OpWordCount(op, wordCount), cast(u32) selector, cast(u32) defaultLabel);

            for i: 0..(operands.count - 2) / 2 - 1 {
               literal := operands[2 + i * 2];
               label   := operands[2 + i * 2 + 1];
               assert(label.type == cast(*Type_Info) SSAId);

               if (literal.type == cast(*Type_Info) u64) {
                  value := literal.value_pointer.(*u64).*;
                  array_add(b, cast(u32) (value & 0xFFFFFFFF), cast(u32) (value >> 32));
               } else {
                  array_add(b, literal.value_pointer.(*u32).*);
               }

               array_add(b, cast(u32) label.value_pointer.(*SSAId).*);
            }
         }

         case .Select; {
            assert(operands.count == 5);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);
            assert(operands[4].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            condition  := operands[2].value_pointer.(*SSAId).*;
            object1    := operands[3].value_pointer.(*SSAId).*;
            object2    := operands[4].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) condition, cast(u32) object1, cast(u32) object2);
         }

         case .LoopMerge; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SpvLoopControlMask);

            mergeBlock     := operands[0].value_pointer.(*SSAId).*;
            continueTarget := operands[1].value_pointer.(*SSAId).*;
            loopControl    := operands[2].value_pointer.(*SpvLoopControlMask).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) mergeBlock, cast(u32) continueTarget, cast(u32) loopControl);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) int); // all parameters are u32

               parameter := operands[it].value_pointer.(*int).*;
               array_add(b, cast(u32) parameter);
            }
         }

         case .ConvertPtrToU; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            pointer    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) pointer);
         }

         case .ConvertUToPtr; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            value      := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) value);
         }

         case .VectorTimesMatrix; #through;
         case .MatrixTimesMatrix; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            left       := operands[2].value_pointer.(*SSAId).*;
            right      := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) left, cast(u32) right);
         }

         case .MatrixTimesVector; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            matrix     := operands[2].value_pointer.(*SSAId).*;
            vector     := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) matrix, cast(u32) vector);
         }

         case .Dot; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            vector1    := operands[2].value_pointer.(*SSAId).*;
            vector2    := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) vector1, cast(u32) vector2);
         }

         case .FunctionCall; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            function   := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) function);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               argument := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx argument);
            }
         }

         case .FunctionParameter; {
            assert(operands.count == 2);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result);
         }

         case .FNegate; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .SNegate; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .CopyLogical; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         case .ExtInst; {
            assert(operands.count >= 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) GLSLstd450 || operands[3].type == cast(*Type_Info) u32); // GLSLstd450, or the number of the instruction of another set (DebugPrintf)

            resultType  := operands[0].value_pointer.(*SSAId).*;
            result      := operands[1].value_pointer.(*SSAId).*;
            set         := operands[2].value_pointer.(*SSAId).*;
            instruction := operands[3].value_pointer.(*u32).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) set, cast(u32) instruction);

            for 4..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx operand);
            }
         }

         case .TraceRayKHR; {
            assert(operands.count == 11);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);
            assert(operands[4].type == cast(*Type_Info) SSAId);
            assert(operands[5].type == cast(*Type_Info) SSAId);
            assert(operands[6].type == cast(*Type_Info) SSAId);
            assert(operands[7].type == cast(*Type_Info) SSAId);
            assert(operands[8].type == cast(*Type_Info) SSAId);
            assert(operands[9].type == cast(*Type_Info) SSAId);
            assert(operands[10].type == cast(*Type_Info) SSAId);

            tlas           := operands[0].value_pointer.(*SSAId).*;
            rayFlags       := operands[1].value_pointer.(*SSAId).*;
            cullMask       := operands[2].value_pointer.(*SSAId).*;
            sbtOffset      := operands[3].value_pointer.(*SSAId).*;
            sbtStride      := operands[4].value_pointer.(*SSAId).*;
            missIndex      := operands[5].value_pointer.(*SSAId).*;
            rayOrigin      := operands[6].value_pointer.(*SSAId).*;
            rayTMin        := operands[7].value_pointer.(*SSAId).*;
            rayDirection   := operands[8].value_pointer.(*SSAId).*;
            rayTMax        := operands[9].value_pointer.(*SSAId).*;
            payload        := operands[10].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) tlas, cast(u32) rayFlags, cast(u32) cullMask, cast(u32) sbtOffset, cast(u32) sbtStride, cast(u32) missIndex, cast(u32) rayOrigin, cast(u32) rayTMin, cast(u32) rayDirection, cast(u32) rayTMax, cast(u32) payload);
         }

         case .TypeAccelerationStructureKHR; {
            assert(operands.count == 1);
            assert(operands[0].type == cast(*Type_Info) SSAId);

            result := operands[0].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) result);
         }

         case .ImageWrite; {
            assert(operands.count >= 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            image       := operands[0].value_pointer.(*SSAId).*;
            coordinate  := operands[1].value_pointer.(*SSAId).*;
            texel       := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) image, cast(u32) coordinate, cast(u32) texel);

            for 3..operands.count - 1 {
               assert(operands[it].type == cast(*Type_Info) SSAId);

               operand := operands[it].value_pointer.(*SSAId).*;
               array_add(b, xx operand);
            }
         }

         case .SDiv; #through;
         case .UDiv; #through;
         case .SRem; #through;
         case .UMod; #through;
         case .FRem; #through;
         case .BitwiseAnd; #through;
         case .BitwiseOr; #through;
         case .BitwiseXor; #through;
         case .ShiftLeftLogical; #through;
         case .ShiftRightLogical; #through;
         case .ShiftRightArithmetic; #through;
         case .SGreaterThan; #through;
         case .SLessThanEqual; #through;
         case .SGreaterThanEqual; #through;
         case .UGreaterThan; #through;
         case .ULessThanEqual; #through;
         case .UGreaterThanEqual; #through;
         case .IEqual; #through;
         case .INotEqual; #through;
         case .FOrdLessThan; #through;
         case .FOrdGreaterThan; #through;
         case .FOrdLessThanEqual; #through;
         case .FOrdGreaterThanEqual; #through;
         case .FOrdEqual; #through;
         case .FUnordNotEqual; #through;
         case .LogicalEqual; #through;
         case .LogicalNotEqual; #through;
         case .LogicalAnd; #through;
         case .VectorTimesScalar; #through;
         case .LogicalOr; {
            assert(operands.count == 4);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);
            assert(operands[3].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand1   := operands[2].value_pointer.(*SSAId).*;
            operand2   := operands[3].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand1, cast(u32) operand2);
         }

         case .LogicalNot; #through;
         case .Not; #through;
         case .ConvertFToS; #through;
         case .ConvertFToU; {
            assert(operands.count == 3);
            assert(operands[0].type == cast(*Type_Info) SSAId);
            assert(operands[1].type == cast(*Type_Info) SSAId);
            assert(operands[2].type == cast(*Type_Info) SSAId);

            resultType := operands[0].value_pointer.(*SSAId).*;
            result     := operands[1].value_pointer.(*SSAId).*;
            operand    := operands[2].value_pointer.(*SSAId).*;

            array_add(b, OpWordCount(op, operands.count), cast(u32) resultType, cast(u32) result, cast(u32) operand);
         }

         // the instructions whose operands are ids and one word literals (enums, u32), see OperandWord
         case .BitCount; #through;
         case .TypeRayQueryKHR; #through;
         case .ConvertUToAccelerationStructureKHR; #through;
         case .RayQueryInitializeKHR; #through;
         case .RayQueryTerminateKHR; #through;
         case .RayQueryGenerateIntersectionKHR; #through;
         case .RayQueryConfirmIntersectionKHR; #through;
         case .RayQueryProceedKHR; #through;
         case .RayQueryGetIntersectionTypeKHR; #through;
         case .RayQueryGetRayTMinKHR; #through;
         case .RayQueryGetRayFlagsKHR; #through;
         case .RayQueryGetIntersectionTKHR; #through;
         case .RayQueryGetIntersectionInstanceCustomIndexKHR; #through;
         case .RayQueryGetIntersectionInstanceIdKHR; #through;
         case .RayQueryGetIntersectionGeometryIndexKHR; #through;
         case .RayQueryGetIntersectionPrimitiveIndexKHR; #through;
         case .RayQueryGetIntersectionBarycentricsKHR; #through;
         case .RayQueryGetIntersectionFrontFaceKHR; #through;
         case .RayQueryGetIntersectionObjectRayDirectionKHR; #through;
         case .RayQueryGetIntersectionObjectRayOriginKHR; #through;
         case .RayQueryGetWorldRayDirectionKHR; #through;
         case .RayQueryGetWorldRayOriginKHR; #through;
         case .RayQueryGetIntersectionObjectToWorldKHR; #through;
         case .RayQueryGetIntersectionWorldToObjectKHR; #through;
         case .RayQueryGetIntersectionTriangleVertexPositionsKHR; #through;
         case .IgnoreIntersectionKHR; #through;
         case .TerminateRayKHR; #through;
         case .ReportIntersectionKHR; #through;
         case .ExecuteCallableKHR; #through;
         case .EmitMeshTasksEXT; #through;
         case .TypeHitObjectEXT; #through;
         case .HitObjectTraceRayEXT; #through;
         case .HitObjectTraceReorderExecuteEXT; #through;
         case .HitObjectRecordFromQueryEXT; #through;
         case .HitObjectRecordMissEXT; #through;
         case .HitObjectRecordEmptyEXT; #through;
         case .HitObjectExecuteShaderEXT; #through;
         case .HitObjectReorderExecuteShaderEXT; #through;
         case .HitObjectGetAttributesEXT; #through;
         case .HitObjectSetShaderBindingTableRecordIndexEXT; #through;
         case .HitObjectIsEmptyEXT; #through;
         case .HitObjectIsHitEXT; #through;
         case .HitObjectIsMissEXT; #through;
         case .HitObjectGetRayTMinEXT; #through;
         case .HitObjectGetRayTMaxEXT; #through;
         case .HitObjectGetRayFlagsEXT; #through;
         case .HitObjectGetWorldRayOriginEXT; #through;
         case .HitObjectGetWorldRayDirectionEXT; #through;
         case .HitObjectGetObjectRayOriginEXT; #through;
         case .HitObjectGetObjectRayDirectionEXT; #through;
         case .HitObjectGetObjectToWorldEXT; #through;
         case .HitObjectGetWorldToObjectEXT; #through;
         case .HitObjectGetIntersectionTriangleVertexPositionsEXT; #through;
         case .ReadClockKHR; #through;
         case .HitObjectGetInstanceCustomIndexEXT; #through;
         case .HitObjectGetInstanceIdEXT; #through;
         case .HitObjectGetGeometryIndexEXT; #through;
         case .HitObjectGetPrimitiveIndexEXT; #through;
         case .HitObjectGetHitKindEXT; #through;
         case .HitObjectGetShaderBindingTableRecordIndexEXT; #through;
         case .HitObjectGetShaderRecordBufferHandleEXT; #through;
         case .ReorderThreadWithHintEXT; #through;
         case .ReorderThreadWithHitObjectEXT; #through;
         case .GroupNonUniformElect; #through;
         case .GroupNonUniformAll; #through;
         case .GroupNonUniformAny; #through;
         case .GroupNonUniformAllEqual; #through;
         case .GroupNonUniformBroadcast; #through;
         case .GroupNonUniformBroadcastFirst; #through;
         case .GroupNonUniformBallot; #through;
         case .GroupNonUniformInverseBallot; #through;
         case .GroupNonUniformBallotBitExtract; #through;
         case .GroupNonUniformBallotBitCount; #through;
         case .GroupNonUniformBallotFindLSB; #through;
         case .GroupNonUniformBallotFindMSB; #through;
         case .GroupNonUniformIAdd; #through;
         case .GroupNonUniformFAdd; #through;
         case .GroupNonUniformIMul; #through;
         case .GroupNonUniformFMul; #through;
         case .GroupNonUniformSMin; #through;
         case .GroupNonUniformUMin; #through;
         case .GroupNonUniformFMin; #through;
         case .GroupNonUniformSMax; #through;
         case .GroupNonUniformUMax; #through;
         case .GroupNonUniformFMax; #through;
         case .GroupNonUniformBitwiseAnd; #through;
         case .GroupNonUniformBitwiseOr; #through;
         case .GroupNonUniformBitwiseXor; #through;
         case .GroupNonUniformLogicalAnd; #through;
         case .GroupNonUniformLogicalOr; #through;
         case .GroupNonUniformLogicalXor; #through;
         case .GroupNonUniformShuffle; #through;
         case .GroupNonUniformShuffleXor; #through;
         case .GroupNonUniformShuffleUp; #through;
         case .GroupNonUniformShuffleDown; #through;
         case .BitReverse; {
            array_add(b, OpWordCount(op, operands.count));
            for operands  array_add(b, OperandWord(it));
         }

         case; assert(false, "not yet implemented! op: %", op);
      }
   } else {
      #assert(false, "not implemented yet! type: %", SPIRV_BUILDER_TYPE);
   }
}

ToSpirvString :: (s: string) -> [] u32 #expand {
   // zero padded
   buffer := NewArray((s.count + 1 + 3) / 4, u32); // + 1 for the null terminator
   memcpy(buffer.data, s.data, s.count);
   return buffer;
}

SpvFunctionControlMaskToString :: (value: SpvFunctionControlMask) -> string {
   if value == {
      case .MaskNone;            return "None";
      case .InlineMask;          return "Inline";
      case .DontInlineMask;      return "DontInline";
      case .PureMask;            return "Pure";
      case .ConstMask;           return "Const";
      case .OptNoneEXTMask;      return "OptNoneEXT";
      case; assert(false, "not implemented"); return "";
   }
}

// an operand that is one word: an id, a u32 literal or an enum of spirv (a group operation, a mask...)
OperandWord :: (operand: Any) -> u32 {
   if (operand.type == cast(*Type_Info) SSAId) return cast(u32) operand.value_pointer.(*SSAId).*;
   assert(operand.type.runtime_size == 4 && (operand.type.type == .INTEGER || operand.type.type == .ENUM), "an operand of one word cant be %", operand.type.*);
   return operand.value_pointer.(*u32).*;
}

OpWordCount :: (op: SpvOp, operandsCount: int) -> u32 #expand {
   // higher 16 bits = word count
   // lower 16 bits  = op
   return cast(u32) ((operandsCount + 1) << 16) | cast(u32) op; // + 1 for this word
}

// this function is called for every identifier that exists in the shader program
// this function writes to "Types, variables and constants" block, so if an identifier doesnt go in that block this function should ignore and skip that identifier instead of asserting.
// i first thought that i should call this functions only on identifiers that goes into the "Types, variables and constants" block, but it is easier to let pass every identifier to this function
// and this function just skips if an identifier doesnt go to the "Types, variables and constants" block instead of asserting false.
//          - apila, 13/04/26
WriteUntypedUniformConstantVariable :: (data: *CompilationData, b: *BuilderType, identifier: Identifier) {
   voidStarUC := New(TypeInfoPointer);
   voidStarUC.pointerTo = cast(*Type_Info) void;
   voidStarUC.storageClass = .UniformConstant;

   typeIdentifier: Identifier = .{ type = ._Type, _type = voidStarUC };
   WriteTypeOrVariableOrConstant(data, b, typeIdentifier);

   WriteSingleInstruction(
      b,
      .UntypedVariableKHR,
      GetSSAId(data, typeIdentifier),
      GetSSAId(data, identifier),
      SpvStorageClass.UniformConstant
   );
}

//
// a type has to be written before the types that use it, which is not possible for a struct that (indirectly) points to itself:
//    Node :: struct { next: *Node; links: *[2] *Node; children: [] Node; }
// spirv solves this with OpTypeForwardPointer: the pointer can be used before its OpTypePointer. it is only allowed for a pointer to a struct,
// so *Node is the one that has to be forward declared, no matter which one of these types is written first (*[2] *Node cant be).
//
// before a type is written, the pointers to all the recursive structs that can be reached from it are forward declared and then the structs are written.
// their OpTypePointers are written as soon as the structs are (see pendingPointers).
//
DeclareRecursivePointers :: (data: *CompilationData, b: *BuilderType, type: *Type_Info) {
   pointers: [..] *TypeInfoPointer;
   defer array_free(pointers);
   CollectStructPointers(type, *pointers, *data.recursivePointersVisited);

   structs: [..] *Type_Info;
   defer array_free(structs);
   for pointers {
      identifier: Identifier = .{ type = ._Type, _type = it };
      if (table_contains(*data.writtenIdentifiers, identifier) || !IsRecursiveStruct(it.pointerTo)) continue;

      WriteSingleInstruction(b, .TypeForwardPointer, GetSSAId(data, identifier), it.storageClass);
      table_add(*data.writtenIdentifiers, identifier, .Written);
      array_add(*data.pendingPointers, identifier);
      array_add(*structs, it.pointerTo);
   }

   for structs  WriteTypeOrVariableOrConstant(data, b, .{ type = ._Type, _type = it });
}

IsRecursiveStruct :: (type: *Type_Info) -> bool {
   pointers: [..] *TypeInfoPointer;
   defer array_free(pointers);
   visited: VisitedTypes;
   defer deinit(*visited);
   CollectStructPointers(type, *pointers, *visited);

   for pointers  if (CompareType(it.pointerTo, type)) return true;
   return false;
}

// the buffer pointers to structs that can be reached from the type, also through other pointers
CollectStructPointers :: (type: *Type_Info, pointers: *[..] *TypeInfoPointer, visited: *VisitedTypes) {
   if (table_contains(visited, type)) return;
   table_add(visited, type, true);

   if type.type == {
      case .STRUCT;
         if (IsNumericVector(type)) return;
         for GetSpirvStructMembers(cast(*Type_Info_Struct) type)  CollectStructPointers(ConvertJaiTypeIfNecessary(it.type, it.notes), pointers, visited);
      case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
         CollectStructPointers((cast(*TypeInfoDecorationlessCopyOfStruct) type).copyOf, pointers, visited);
      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         elementType := tia.element_type;
         if (tia.array_type == .VIEW)  elementType = GetPointerType(elementType, .PhysicalStorageBuffer); // the data of the view
         CollectStructPointers(elementType, pointers, visited);
      case .VARIANT;
         CollectStructPointers(UnwindVariantsAllTheWay(type), pointers, visited);
      case TYPE_INFO_RUNTIME_ARRAY_TAG;
         CollectStructPointers((cast(*TypeInfoRuntimeArray) type).elementType, pointers, visited);
      case TYPE_INFO_POINTER_TAG;
         tip := cast(*TypeInfoPointer) type;
         if (tip.storageClass == .PhysicalStorageBuffer && tip.pointerTo.type == .STRUCT)  array_add(pointers, tip);
         CollectStructPointers(tip.pointerTo, pointers, visited);
   }
}

WriteTypeOrVariableOrConstant :: (data: *CompilationData, b: *BuilderType, identifier: Identifier) {
   currentStatus := table_find_pointer(*data.writtenIdentifiers, identifier);
   if (currentStatus != null) {
      if (false) {
      } else if (currentStatus.* == .BeingProcessed) {
         assert(false, "identifier: %. recursion detected. a type depends on itself.", identifier);
      } else if (currentStatus.* == .Written) {
         return;
      }
   }

   if (identifier.type == ._Type) {
      DeclareRecursivePointers(data, b, identifier._type);
      if (table_contains(*data.writtenIdentifiers, identifier)) return; // a recursive struct uses this type, so it is written now
   }

   status, newlyAdded := find_or_add(*data.writtenIdentifiers, identifier);
   assert(newlyAdded);
   status.* = .BeingProcessed;

   defer {
      status = table_find_pointer(*data.writtenIdentifiers, identifier);
      assert(status != null);
      status.* = .Written;

      // write the OpTypePointer of forward declared pointers whose pointee is now written
      for data.pendingPointers {
         tip := cast(*TypeInfoPointer) it._type;
         pointerToIdentifier: Identifier = .{ type = ._Type, _type = GetPointeeMemoryType(tip) };
         pointerToStatus := table_find_pointer(*data.writtenIdentifiers, pointerToIdentifier);
         if (pointerToStatus == null || pointerToStatus.* != .Written) continue;

         WriteSingleInstruction(
            b,
            .TypePointer,
            GetSSAId(data, it),
            tip.storageClass,
            GetSSAId(data, pointerToIdentifier)
         );

         remove it;
      }
   }

   dependencies := table_find_pointer(*data.extraTypeDependencies, identifier);
   if (dependencies != null) {
      for dependencies.* {
         WriteTypeOrVariableOrConstant(data, b, it);
         remove it;
      }
   }

   if #complete identifier.type == {
      case .Invalid; assert(false);
      case .IntLiteral;
         intLiteralType: Type;
         #if (false) {
         } else if (identifier.intLiteral.bitSize == 8) {
            intLiteralType = ifx identifier.intLiteral.unsigned then u8 else s8;
         } else if (identifier.intLiteral.bitSize == 16) {
            intLiteralType = ifx identifier.intLiteral.unsigned then u16 else s16;
         } else if (identifier.intLiteral.bitSize == 32) {
            if (identifier.intLiteral.unsigned) {
               intLiteralType = u32;
            } else {
               intLiteralType = s32;
            }
         } else if (identifier.intLiteral.bitSize == 64) {
            if (identifier.intLiteral.unsigned) {
               intLiteralType = u64;
            } else {
               intLiteralType = s64;
            }
         } else {
            assert(false, "identifier.intLiteral.bitSize: %, not implemented yet!", identifier.intLiteral.bitSize);
         }

         intIdentifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) intLiteralType };
         WriteTypeOrVariableOrConstant(data, b, intIdentifier);

         operands: [..] Any;
         array_add(*operands, GetSSAId(data, intIdentifier));
         array_add(*operands, GetSSAId(data, identifier));

         // literals narrower than 32 bits still take a whole word. for unsigned types the high bits must be zero, for signed types they are the sign extension.
         if (identifier.intLiteral.unsigned) {
            if (identifier.intLiteral.bitSize == 8) {
               array_add(*operands, cast(u32) (identifier.intLiteral.value._u64 & 0xFF));
            } else if (identifier.intLiteral.bitSize == 16) {
               array_add(*operands, cast(u32) (identifier.intLiteral.value._u64 & 0xFFFF));
            } else if (identifier.intLiteral.bitSize == 32) {
               array_add(*operands, cast(u32) identifier.intLiteral.value._u64);
            } else if (identifier.intLiteral.bitSize == 64) {
               array_add(*operands, cast(u64) identifier.intLiteral.value._u64);
            } else {
               assert(false);
            }
         } else {
            if (identifier.intLiteral.bitSize == 8) {
               array_add(*operands, cast(s32) cast,trunc(s8) identifier.intLiteral.value._s64);
            } else if (identifier.intLiteral.bitSize == 16) {
               array_add(*operands, cast(s32) cast,trunc(s16) identifier.intLiteral.value._s64);
            } else if (identifier.intLiteral.bitSize == 32) {
               array_add(*operands, cast(s32) identifier.intLiteral.value._s64);
            } else if (identifier.intLiteral.bitSize == 64) {
               array_add(*operands, cast(s64) identifier.intLiteral.value._s64);
            } else {
               assert(false);
            }
         }

         WriteSingleInstruction(
            b,
            .Constant,
            .. operands
         );

      case .FloatLiteral;
         floatIdentifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f32 };
         WriteTypeOrVariableOrConstant(data, b, floatIdentifier);

         WriteSingleInstruction(
            b,
            .Constant,
            GetSSAId(data, floatIdentifier),
            GetSSAId(data, identifier),
            identifier.floatLiteral
         );

      case .Float64Literal;
         floatIdentifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f64 };
         WriteTypeOrVariableOrConstant(data, b, floatIdentifier);

         WriteSingleInstruction(
            b,
            .Constant,
            GetSSAId(data, floatIdentifier),
            GetSSAId(data, identifier),
            identifier.float64Literal
         );

      case .Function;
         return;

      case ._Type;
         type := identifier._type;

         // intrinsics
         numericInfo, isNumeric := GetNumericInfo(type);
         if (isNumeric) {
            if (numericInfo.components > 1) {
               elementIdentifier: Identifier = .{ type = ._Type, _type = GetNumericType(numericInfo.kind, numericInfo.bitSize, 1) };
               WriteTypeOrVariableOrConstant(data, b, elementIdentifier);

               WriteSingleInstruction(
                  b,
                  .TypeVector,
                  GetSSAId(data, identifier),
                  GetSSAId(data, elementIdentifier),
                  numericInfo.components
               );
               return;
            }

            if numericInfo.kind == {
               case .Bool;
                  WriteSingleInstruction(
                     b,
                     .TypeBool,
                     GetSSAId(data, identifier)
                  );
               case .Signed; #through;
               case .Unsigned;
                  WriteSingleInstruction(
                     b,
                     .TypeInt,
                     GetSSAId(data, identifier),
                     numericInfo.bitSize,
                     ifx numericInfo.kind == .Signed then 1 else 0
                  );
               case .Float;
                  WriteSingleInstruction(
                     b,
                     .TypeFloat,
                     GetSSAId(data, identifier),
                     numericInfo.bitSize
                  );
            }
            return;
         }

         if (CompareType(type, cast(*Type_Info) f32x2x2)) {
            float2Identifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f32x2 };
            WriteTypeOrVariableOrConstant(data, b, float2Identifier);

            WriteSingleInstruction(
               b,
               .TypeMatrix,
               GetSSAId(data, identifier),
               GetSSAId(data, float2Identifier),
               2
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) f32x3x3)) {
            float3Identifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f32x3 };
            WriteTypeOrVariableOrConstant(data, b, float3Identifier);

            WriteSingleInstruction(
               b,
               .TypeMatrix,
               GetSSAId(data, identifier),
               GetSSAId(data, float3Identifier),
               3
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) f32x4x4)) {
            float4Identifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f32x4 };
            WriteTypeOrVariableOrConstant(data, b, float4Identifier);

            WriteSingleInstruction(
               b,
               .TypeMatrix,
               GetSSAId(data, identifier),
               GetSSAId(data, float4Identifier),
               4
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) f32x3x4)) {
            float3Identifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) f32x3 };
            WriteTypeOrVariableOrConstant(data, b, float3Identifier);

            WriteSingleInstruction(
               b,
               .TypeMatrix,
               GetSSAId(data, identifier),
               GetSSAId(data, float3Identifier),
               4
            );
            return;
         }

         // do i need this seperately?
         // doesnt the general .STRUCT case below already do the same?
         //       - apila, 07/09/26
         if (CompareType(type, cast(*Type_Info) MeshPipelinePushData)) {
            tip := New(TypeInfoPointer);
            tip.pointerTo = cast(*Type_Info) void;
            tip.storageClass = .PhysicalStorageBuffer;
            voidStar: Identifier = .{ type = ._Type, _type = tip };
            WriteTypeOrVariableOrConstant(data, b, voidStar);

            WriteSingleInstruction(
               b,
               .TypeStruct,
               GetSSAId(data, identifier),
               GetSSAId(data, voidStar), // task
               GetSSAId(data, voidStar), // mesh
               GetSSAId(data, voidStar)  // fragment
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) TypeInfoSampledImage)) {
            tisi := cast(*TypeInfoSampledImage) type;

            imageIdentifier: Identifier = .{ type = ._Type, _type = tisi.image };
            WriteTypeOrVariableOrConstant(data, b, imageIdentifier);

            WriteSingleInstruction(
               b,
               .TypeSampledImage,
               GetSSAId(data, identifier),
               GetSSAId(data, imageIdentifier)
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) __Sampler__)) {
            WriteSingleInstruction(
               b,
               .TypeSampler,
               GetSSAId(data, identifier)
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) __TLAS__)) {
            WriteSingleInstruction(
               b,
               .TypeAccelerationStructureKHR,
               GetSSAId(data, identifier)
            );
            return;
         }

         if (CompareType(type, cast(*Type_Info) RayQuery)) {
            RequireRayQuery(data);
            WriteSingleInstruction(b, .TypeRayQueryKHR, GetSSAId(data, identifier));
            return;
         }

         if (CompareType(type, cast(*Type_Info) HitObject)) {
            WriteSingleInstruction(b, .TypeHitObjectEXT, GetSSAId(data, identifier));
            return;
         }

         ti := cast(*Type_Info) type;

         assert(ti.type != .POINTER);

         if (ti.type == TYPE_INFO_IMAGE_TAG) {
            tii := cast(*TypeInfoImage) ti;

            sampledTypeIdentifier: Identifier = .{ type = ._Type, _type = tii.sampledType };
            WriteTypeOrVariableOrConstant(data, b, sampledTypeIdentifier);

            WriteSingleInstruction(
               b,
               .TypeImage,
               GetSSAId(data, identifier),
               GetSSAId(data, sampledTypeIdentifier),
               tii.dimensionality,
               tii.depth,
               tii.arrayed,
               tii.ms,
               tii.sampled,
               tii.imageFormat
            );

            return;
         } else if (ti.type == TYPE_INFO_RUNTIME_ARRAY_TAG) {
            tira := cast(*TypeInfoRuntimeArray) ti;

            elementTypeIdentifier: Identifier = .{ type = ._Type, _type = GetMemoryType(tira.elementType) };
            WriteTypeOrVariableOrConstant(data, b, elementTypeIdentifier);

            WriteSingleInstruction(
               b,
               .TypeRuntimeArray,
               GetSSAId(data, identifier),
               GetSSAId(data, elementTypeIdentifier)
            );

            return;
         } else if (ti.type == TYPE_INFO_SAMPLED_IMAGE_TAG) {
            tisi := cast(*TypeInfoSampledImage) ti;

            imageIdentifier: Identifier = .{ type = ._Type, _type = tisi.image };
            WriteTypeOrVariableOrConstant(data, b, imageIdentifier);

            WriteSingleInstruction(
               b,
               .TypeSampledImage,
               GetSSAId(data, identifier),
               GetSSAId(data, imageIdentifier)
            );

            return;
         } else if (ti.type == TYPE_INFO_POINTER_TAG) {
            tip := cast(*TypeInfoPointer) ti;

            if (CompareType(tip.pointerTo, cast(*Type_Info) void)) {
               // VUID-StandaloneSpirv-OpTypeUntypedPointerKHR-11417
               // The Storage Class of OpTypeUntypedPointerKHR must be Image, UniformConstant,Workgroup, StorageBuffer, Uniform, PushConstant, or PhysicalStorageBuffer
               assert(tip.storageClass == .Image || tip.storageClass == .UniformConstant || tip.storageClass == .Workgroup ||
                     tip.storageClass == .StorageBuffer || tip.storageClass == .Uniform || tip.storageClass == .PushConstant ||
                     tip.storageClass == .PhysicalStorageBuffer,
                     "storageClass: %, type: %", tip.storageClass, type
               );

               WriteSingleInstruction(
                  b,
                  .TypeUntypedPointerKHR,
                  GetSSAId(data, identifier),
                  tip.storageClass
               );
            } else {
               AssertNotProcedurePointer(tip.pointerTo);
               pointerToIdentifier: Identifier = .{ type = ._Type, _type = GetPointeeMemoryType(tip) };

               WriteTypeOrVariableOrConstant(data, b, pointerToIdentifier);

               WriteSingleInstruction(
                  b,
                  .TypePointer,
                  GetSSAId(data, identifier),
                  tip.storageClass,
                  GetSSAId(data, pointerToIdentifier)
               );
            }

            return;
         }

         if (ti.type == .STRUCT || ti.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) {
            tis: *Type_Info_Struct;
            if (ti.type == .STRUCT) {
               tis = cast(*Type_Info_Struct) ti;
            } else if (ti.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) {
               tidcos := cast(*TypeInfoDecorationlessCopyOfStruct) ti;
               tis = tidcos.copyOf;
            } else {
               assert(false);
            }

            operands: [..] Any;
            array_add(*operands, GetSSAId(data, identifier));

            for GetSpirvStructMembers(tis) {
               assert((it.flags & .OVERLAY) == 0, "%.% is an #overlay of another member, the members of a spirv struct cant overlap. use a union", tis.name, it.name);

               AssertNotProcedurePointer(it.type, tis, it.name);

               memberType := ConvertJaiTypeIfNecessary(it.type, it.notes);
               if (ti.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) memberType = GetFunctionStorageClassType(memberType);
               if (!CompareType(tis, cast(*Type_Info) SpirvIntrinsics.MeshPerPrimitive)) memberType = GetMemoryType(memberType); // its cullPrimitive is a builtin

               memberTypeIdentifier: Identifier = .{ type = ._Type, _type = memberType };
               WriteTypeOrVariableOrConstant(data, b, memberTypeIdentifier);

               array_add(*operands, ac(GetSSAId(data, memberTypeIdentifier)));
            }

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; %\n", tis.name);
            }

            WriteSingleInstruction(
               b,
               .TypeStruct,
               .. operands
            );

            return;
         }

         // the type of a spirv function (see GetFunctionSpirvType). a procedure pointer never gets here (see AssertNotProcedurePointer)
         if (ti.type == .PROCEDURE) {
            tip := cast(*Type_Info_Procedure) ti;

            returnTypeIdentifier := GetReturnTypeIdentifier(tip);
            WriteTypeOrVariableOrConstant(data, b, returnTypeIdentifier);

            operands: [..] Any;
            array_add(*operands, GetSSAId(data, identifier));
            array_add(*operands, GetSSAId(data, returnTypeIdentifier));

            for tip.argument_types {
               assert(it.type != .POINTER); // they are TypeInfoPointer (see GetFunctionSpirvType)

               argumentType := it;
               argumentTypeIdentifier: Identifier = .{ type = ._Type, _type = argumentType };
               WriteTypeOrVariableOrConstant(data, b, argumentTypeIdentifier);

               array_add(*operands, ac(GetSSAId(data, argumentTypeIdentifier)));
            }

            WriteSingleInstruction(
               b,
               .TypeFunction,
               .. operands
            );

            return;
         }

         if (ti.type == .ARRAY) {
            tia := cast(*Type_Info_Array) ti;
            if tia.array_type == {
               case .FIXED; {
                  elementType := tia.element_type;
                  assert(tia.element_type.type != .POINTER, "the pointers in an array have to be TypeInfoPointer, see ConvertJaiTypeIfNecessary");
                  elementTypeIdentifier: Identifier = .{ type = ._Type, _type = GetMemoryType(elementType) };
                  WriteTypeOrVariableOrConstant(data, b, elementTypeIdentifier);

                  arraySizeIdentifier: Identifier = .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx tia.array_count, bitSize = 32 } };
                  WriteTypeOrVariableOrConstant(data, b, arraySizeIdentifier);

                  WriteSingleInstruction(
                     b,
                     .TypeArray,
                     GetSSAId(data, identifier),
                     GetSSAId(data, elementTypeIdentifier),
                     GetSSAId(data, arraySizeIdentifier)
                  );
               }

               case .VIEW; {
                  // struct { count: int, data: *type };

                  elementType := tia.element_type;
                  assert(tia.element_type.type != .POINTER, "the pointers in an array have to be TypeInfoPointer, see ConvertJaiTypeIfNecessary");
                  countMemberTypeIdentifier: Identifier = .{ type = ._Type, _type = type_info(int) };

                  // hardcoding PhysicalStorageBuffer just like that because im a good programmer
                  dataMemberTypeIdentifier := GetPointerTypeIdentifier(elementType, .PhysicalStorageBuffer);

                  WriteTypeOrVariableOrConstant(data, b, countMemberTypeIdentifier);
                  WriteTypeOrVariableOrConstant(data, b, dataMemberTypeIdentifier);

                  WriteSingleInstruction(
                     b,
                     .TypeStruct,
                     GetSSAId(data, identifier),
                     GetSSAId(data, countMemberTypeIdentifier),
                     GetSSAId(data, dataMemberTypeIdentifier)
                  );
               }

               case .RESIZABLE; {
                  assert(false, "pls dont use resizable. thanks.");
               }

               case; {
                  assert(false, "unreachable Clueless");
               }
            }

            return;
         }

         assert(false, "the type % is not supported in a shader. a distinct type can only be a distinct number, bool, struct or enum in memory", TypeName(type));

      case .Void;
         WriteSingleInstruction(
            b,
            .TypeVoid,
            GetSSAId(data, .{ type = .Void })
         );

      case .Variable;
         if (IdentifierCompare(identifier, data.meshVertexOutVariableIdentifier) || // [] MeshVertexOut
               IdentifierCompare(identifier, data.meshPrimitiveOutVariableIdentifier) || // [] MeshPrimitiveOut
               IdentifierCompare(identifier, meshVerticesVariableIdentifier) ||
               IdentifierCompare(identifier, meshPrimitivesVariableIdentifier) ||
               GetMeshPrimitiveIndicesIndex(identifier) != -1
            ) {

            storageClass: SpvStorageClass = .Output;
            typeIdentifier := GetVariableTypeIdentifier(data, identifier);
            pointerIdentifier := GetPointerTypeIdentifier(typeIdentifier, storageClass);
            WriteTypeOrVariableOrConstant(data, b, typeIdentifier);
            WriteTypeOrVariableOrConstant(data, b, pointerIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; %\n", name);
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerIdentifier),
               GetSSAId(data, identifier),
               storageClass,
            );
         } else if(IdentifierCompare(identifier, data.fragmentVertexInVariableIdentifier) ||
                   IdentifierCompare(identifier, data.fragmentPrimitiveInVariableIdentifier)) {
            storageClass := SpvStorageClass.Input;
            typeIdentifier := GetVariableTypeIdentifier(data, identifier);
            pointerIdentifier := GetPointerTypeIdentifier(typeIdentifier, storageClass);
            WriteTypeOrVariableOrConstant(data, b, pointerIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; %\n", name);
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerIdentifier),
               GetSSAId(data, identifier),
               storageClass,
            );
         } else if(IdentifierCompare(identifier, data.shaderDataPointerVariableIdentifier)) {
            type := identifier.variable.declaration.type;
            assert(type.type == .POINTER);

            variableType := ConvertJaiTypeIfNecessary(type, string.[]);

            variableTypeIdentifier: Identifier = .{ type = ._Type, _type = variableType };
            WriteTypeOrVariableOrConstant(data, b, variableTypeIdentifier);

            pointerIdentifier := GetPointerTypeIdentifier(variableType, .Private);
            WriteTypeOrVariableOrConstant(data, b, pointerIdentifier);

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerIdentifier),
               GetSSAId(data, identifier),
               SpvStorageClass.Private
            );
         } else if(IdentifierCompare(identifier, data.incomingRayPayloadVariableIdentifier)) {
            storageClass := SpvStorageClass.IncomingRayPayloadKHR;
            returnTypeIdentifier := GetPointerTypeIdentifier(identifier.variable.declaration.type, storageClass);
            WriteTypeOrVariableOrConstant(data, b, returnTypeIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; payload [%]\n", it_index);
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, returnTypeIdentifier),
               GetSSAId(data, identifier),
               storageClass
            );
         } else if(IdentifierCompare(identifier, meshPipelinePushDataVariableIdentifier)) {
            pointerType := New(TypeInfoPointer);
            pointerType.pointerTo = cast(*Type_Info) MeshPipelinePushData;
            pointerType.storageClass = .PushConstant;

            pointerTypeIdentifier: Identifier = .{ type = ._Type, _type = pointerType };
            WriteTypeOrVariableOrConstant(data, b, pointerTypeIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; push data variable\n");
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerTypeIdentifier),
               GetSSAId(data, identifier),
               SpvStorageClass.PushConstant
            );
         } else if(IdentifierCompare(identifier, rtxPipelinePushDataVariableIdentifier)) {
            pointerType := New(TypeInfoPointer);
            pointerType.pointerTo = cast(*Type_Info) RtxPipelinePushData;
            pointerType.storageClass = .PushConstant;

            pointerTypeIdentifier: Identifier = .{ type = ._Type, _type = pointerType };
            WriteTypeOrVariableOrConstant(data, b, pointerTypeIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; push data variable\n");
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerTypeIdentifier),
               GetSSAId(data, identifier),
               SpvStorageClass.PushConstant
            );
         } else if(IdentifierCompare(identifier, computePipelinePushDataVariableIdentifier)) {
            pointerType := New(TypeInfoPointer);
            pointerType.pointerTo = cast(*Type_Info) ComputePipelinePushData;
            pointerType.storageClass = .PushConstant;

            pointerTypeIdentifier: Identifier = .{ type = ._Type, _type = pointerType };
            WriteTypeOrVariableOrConstant(data, b, pointerTypeIdentifier);

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, pointerTypeIdentifier),
               GetSSAId(data, identifier),
               SpvStorageClass.PushConstant
            );
         } else if(IdentifierCompare(identifier, samplerHeapVariableIdentifier)) {
            WriteUntypedUniformConstantVariable(data, b, identifier);
         } else if(IdentifierCompare(identifier, imageHeapVariableIdentifier)) {
            WriteUntypedUniformConstantVariable(data, b, identifier);
         } else if(GetBuiltinVariableIndex(identifier) != -1) {
            builtin := BUILTIN_VARIABLES[GetBuiltinVariableIndex(identifier)];
            pointerType := New(TypeInfoPointer);
            pointerType.pointerTo = GetFunctionStorageClassType(identifier.variable.declaration.type); // Input and Output dont have an explicit layout
            if (builtin.builtIn == .SampleMask)  pointerType.pointerTo = CreateTypeInfoArrayFixedSize(pointerType.pointerTo, 1);
            pointerType.storageClass = builtin.storageClass;

            typeIdentifier: Identifier = .{ type = ._Type, _type = pointerType };
            WriteTypeOrVariableOrConstant(data, b, typeIdentifier);

            #if SPIRV_BUILDER_TYPE == .String {
               print_to_builder(b, "; % variable\n", BUILTIN_VARIABLES[GetBuiltinVariableIndex(identifier)].name);
            }

            WriteSingleInstruction(
               b,
               .Variable,
               GetSSAId(data, typeIdentifier),
               GetSSAId(data, identifier),
               builtin.storageClass
            );
         } else {
            for data.fragmentOutputIdentifiers {
               if (IdentifierCompare(identifier, it)) {
                  storageClass := SpvStorageClass.Output;
                  returnTypeIdentifier := GetPointerTypeIdentifier(it.variable.declaration.type, storageClass);
                  WriteTypeOrVariableOrConstant(data, b, returnTypeIdentifier);

                  #if SPIRV_BUILDER_TYPE == .String {
                     print_to_builder(b, "; fragment output [%]\n", it_index);
                  }

                  WriteSingleInstruction(
                     b,
                     .Variable,
                     GetSSAId(data, returnTypeIdentifier),
                     GetSSAId(data, identifier),
                     storageClass,
                  );

                  return;
               }
            }

            for data.interfaceVariableIdentifiers {
               if (IdentifierCompare(identifier, it)) {
                  variableType := GetNodeType(it.variable.declaration);

                  storageClass := GetVariableStorageClass(data, it);
                  pointerTypeIdentifier := GetPointerTypeIdentifier(variableType, storageClass);
                  WriteTypeOrVariableOrConstant(data, b, pointerTypeIdentifier);

                  WriteSingleInstruction(
                     b,
                     .Variable,
                     GetSSAId(data, pointerTypeIdentifier),
                     GetSSAId(data, identifier),
                     storageClass
                  );
                  NoteBufferPointerDeclaration(data, GetSSAId(data, identifier), pointerTypeIdentifier._type);

                  return;
               }
            }

            for data.rayPayloadVariableIdentifiers {
               if (IdentifierCompare(identifier, it)) {
                  storageClass := SpvStorageClass.RayPayloadKHR;
                  returnTypeIdentifier := GetPointerTypeIdentifier(it.variable.declaration.type, storageClass);
                  WriteTypeOrVariableOrConstant(data, b, returnTypeIdentifier);

                  #if SPIRV_BUILDER_TYPE == .String {
                     print_to_builder(b, "; payload [%]\n", it_index);
                  }

                  WriteSingleInstruction(
                     b,
                     .Variable,
                     GetSSAId(data, returnTypeIdentifier),
                     GetSSAId(data, identifier),
                     storageClass
                  );

                  return;
               }
            }

            // assert(false, "identifier: %. i guess all variables in \"Types, variables and constants\" block is builtin (user cant define a variable that goes in this block, i think)", identifier);
            // print("WARNING    variable: %. skipped!\n", identifier.variable.declaration.*);
            return;
         }

      case .CompositeLiteral; {
         typeIdentifier: Identifier = .{ type = ._Type, _type = identifier.compositeLiteral.type };
         WriteTypeOrVariableOrConstant(data, b, typeIdentifier);

         operands: [..] Any;
         array_add(*operands, GetSSAId(data, typeIdentifier));
         array_add(*operands, GetSSAId(data, identifier));

         isVector := IsNumericVector(identifier.compositeLiteral.type);
         for identifier.compositeLiteral.arguments {
            argument := ifx isVector then it.* else GetMemoryConstant(it.*);
            WriteTypeOrVariableOrConstant(data, b, argument);
            array_add(*operands, ac(GetSSAId(data, argument)));
         }


         WriteSingleInstruction(
            b,
            .ConstantComposite,
            .. operands
         );
      }

      case .BoolLiteral;
         typeIdentifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) bool };
         WriteTypeOrVariableOrConstant(data, b, typeIdentifier);

         if (identifier.boolLiteral == true) {
            WriteSingleInstruction(
               b,
               .ConstantTrue,
               GetSSAId(data, typeIdentifier),
               GetSSAId(data, identifier),
            );
         } else {
            WriteSingleInstruction(
               b,
               .ConstantFalse,
               GetSSAId(data, typeIdentifier),
               GetSSAId(data, identifier),
            );
         }

      case .NullConstant;
         assert(!ContainsBufferPointer(GetDecoratedType(identifier.nullConstant)), "% has a pointer to buffer memory in it, it cant be an OpConstantNull. see GenerateDefaultValueWithPointers", TypeName(identifier.nullConstant));
         typeIdentifier: Identifier = .{ type = ._Type, _type = identifier.nullConstant };
         WriteTypeOrVariableOrConstant(data, b, typeIdentifier);

         WriteSingleInstruction(
            b,
            .ConstantNull,
            GetSSAId(data, typeIdentifier),
            GetSSAId(data, identifier)
         );

      case .ConstantSizeOf;
         intIdentifier: Identifier = .{ type = ._Type, _type = cast(*Type_Info) s32 };
         WriteTypeOrVariableOrConstant(data, b, intIdentifier);

         typeIdentifier: Identifier = .{ type = ._Type, _type = identifier.constantSizeOf };
         WriteTypeOrVariableOrConstant(data, b, typeIdentifier);


         WriteSingleInstruction(
            b,
            .ConstantSizeOfEXT,
            GetSSAId(data, intIdentifier),
            GetSSAId(data, identifier),
            GetSSAId(data, typeIdentifier)
         );
   }
}

// ac: Any copy
ac :: (obj: $T) -> Any #expand {
   copy := New(T);
   copy.* = obj;

   result: Any;
   result.value_pointer = copy;
   result.type = type_info(T);
   return result;
}

// meshData = cast(*MeshData) __push_data__.meshData;
MakeShaderDataPointerAssignmentStatement :: (shaderDataPointerDeclaration: *Code_Declaration, shaderType: ShaderType) -> *Code_Binary_Operator {
   assignment := New(Code_Binary_Operator);
   assignment.operator_type = #char "=";

   assignment.type = cast(*Type_Info) void;

   left := New(Code_Ident);
   left.type = shaderDataPointerDeclaration.type;

   right := New(Code_Cast);
   right.type = shaderDataPointerDeclaration.type;

   assignment.left = left;
   assignment.right = right;

   left.name = shaderDataPointerDeclaration.entry.name;
   left.resolved_declaration = shaderDataPointerDeclaration;

   right.target_type = shaderDataPointerDeclaration.type_inst;

   // the push data variable of the stage, and its member that has the address of the shader's data
   pushData: *Code_Declaration;
   memberName: string;
   if shaderType == {
      case .Task;       pushData = meshPipelinePushDataVariableIdentifier.variable.declaration;     memberName = "taskData";
      case .Mesh;       pushData = meshPipelinePushDataVariableIdentifier.variable.declaration;     memberName = "meshData";
      case .Fragment;   pushData = meshPipelinePushDataVariableIdentifier.variable.declaration;     memberName = "fragmentData";
      case .Rgen;       pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rgenData";
      case .Rchit;      pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rchitData";
      case .Rmiss;      pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rmissData";
      case .Rahit;      pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rahitData";
      case .Rint;       pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rintData";
      case .Rcall;      pushData = rtxPipelinePushDataVariableIdentifier.variable.declaration;      memberName = "rcallData";
      case .Compute;    pushData = computePipelinePushDataVariableIdentifier.variable.declaration;  memberName = "computeData";
      case; assert(false, "not yet implemented! type: %", shaderType);
   }

   // the tree of "__push_data__.member", typed, made from the program's declarations. it isnt made with compiler_get_nodes(code_of(...)):
   // that only exists at compile time, and the compiler can be built as a native library (VulkanJai does it) since compile time code is slow.
   pushDataType := cast(*Type_Info_Struct) pushData.type;
   assert(pushData.type.type == .STRUCT, "% isnt a struct", pushData.name);
   found, pushDataStruct := table_find(*structDefinitions, pushDataType);
   assert(found, "the definition of % (the type of %) isnt known", pushDataType.name, pushData.name);

   member: *Code_Declaration;
   for pushDataStruct.block.members {
      if (it.kind == .DECLARATION && it.name == memberName)  member = cast(*Code_Declaration) it;
   }
   assert(member != null, "% has no member %", pushDataType.name, memberName);

   pushDataIdent := New(Code_Ident);
   pushDataIdent.name = pushData.name;
   pushDataIdent.type = pushData.type;
   pushDataIdent.resolved_declaration = pushData;

   memberIdent := New(Code_Ident);
   memberIdent.name = member.name;
   memberIdent.type = member.type;
   memberIdent.resolved_declaration = member;

   dot := New(Code_Binary_Operator);
   dot.operator_type = #char ".";
   dot.left = pushDataIdent;
   dot.right = memberIdent;
   dot.type = member.type;

   right.expression = dot;

   return assignment;
}

nameof :: ($c: Code, $loc := #caller_location) -> string #expand {
   return #run -> string {
      using _ :: #import "Compiler";
      node := compiler_get_nodes(c);
      assert(node.kind == .IDENT, "Argument to nameof must be identifier", loc=loc);
      return node.(*Code_Ident).name;
   };
}

GetStorageClassFromNote :: (note: string) -> SpvStorageClass {
   if note == {
      case PHYSICAL_STORAGE_BUFFER_QUALIFIER;   return .PhysicalStorageBuffer;
      case FUNCTION_QUALIFIER;                  return .Function;
      case RAY_PAYLOAD_QUALIFIER;               return .RayPayloadKHR;
      case INCOMING_RAY_PAYLOAD_QUALIFIER;      return .IncomingRayPayloadKHR;
      case WORKGROUP_QUALIFIER;                 return .Workgroup;
      case TASK_PAYLOAD_QUALIFIER;              return .TaskPayloadWorkgroupEXT;
      case HIT_ATTRIBUTE_QUALIFIER;             return .HitAttributeKHR;
      case CALLABLE_DATA_QUALIFIER;             return .CallableDataKHR;
      case INCOMING_CALLABLE_DATA_QUALIFIER;    return .IncomingCallableDataKHR;
      case HIT_OBJECT_ATTRIBUTE_QUALIFIER;      return .HitObjectAttributeEXT;
   }

   assert(false, "note: %", note);
   return 0;
}

FlattenStorageClasses :: (type: *Type_Info) -> [] SpvStorageClass {
   storageClasses: [..] SpvStorageClass;

   current := type;
   while (current.type == TYPE_INFO_POINTER_TAG) {
      tip := cast(*TypeInfoPointer) current;

      array_add(*storageClasses, tip.storageClass);

      current = tip.pointerTo;
   }

   return storageClasses;
}

// ****int returns int
GetBaseType :: (type: *Type_Info) -> *Type_Info {
   current := type;
   while (current.type == .POINTER) {
      tip := cast(*Type_Info_Pointer) current;
      current = tip.pointer_to;
   }

   return current;
}

GetIndirectionLevelSpirvPointer :: (type: *Type_Info) -> int {
   indirectionLevel := 0;

   current := type;
   while (current.type == TYPE_INFO_POINTER_TAG) {
      tip := cast(*TypeInfoPointer) current;

      indirectionLevel += 1;
      current = tip.pointerTo;
   }

   return indirectionLevel;
}

GetIndirectionLevelJaiPointer :: (type: *Type_Info) -> int {
   indirectionLevel := 0;

   current := type;
   while (current.type == .POINTER) {
      tip := cast(*Type_Info_Pointer) current;

      indirectionLevel += 1;
      current = tip.pointer_to;
   }

   return indirectionLevel;
}

//
// i realized couple days ago that having pointers to function pointers is not legal in spirv.
// so this whole qualifier nonsense no more. wasted energy. correct approach is to just assume PhysicalStorageBuffer
//          - apila, 09/06/26
//
// the pointers in an array are pointers to buffer memory too. (a pointer to anything else cant be stored)
//

// structs are not converted since the member notes are sufficient
ConvertJaiTypeIfNecessary :: (type: *Type_Info, notes: [] string) -> *Type_Info {
   assert(type != null);

   // an array of pointers (or of arrays of pointers) is an array of TypeInfoPointer. an array without pointers is not converted
   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;
      elementType := ConvertJaiTypeIfNecessary(tia.element_type, string.[]);
      if (elementType == tia.element_type) return type;

      converted := New(Type_Info_Array);
      converted.* = tia.*;
      converted.element_type = elementType;
      return converted;
   }

   if (type.type != .POINTER) {
      return type;
   }

   indirectionLevel := GetIndirectionLevelJaiPointer(type);

   // assertions
   {
      if (notes.count > indirectionLevel) {
         b: String_Builder;

         for notes {
            print_to_builder(*b, "%, ", it);
         }

         print_to_builder(*b, "| indirectionLevel: %, notes.count: %", indirectionLevel, notes.count);
         assert(false, builder_to_string(*b));
      }

      if (notes.count > 0 && notes.count < indirectionLevel) {
         lastStorage := GetStorageClassFromNote(notes[notes.count - 1]);
         assert(lastStorage != .Function);
      }
   }

   newPointers := NewArray(indirectionLevel, TypeInfoPointer);

   current := type;
   for 0..indirectionLevel - 1 {
      assert(current.type == .POINTER, "type: %", current.type);
      tip := cast(*Type_Info_Pointer) current;
      defer current = tip.pointer_to;

      // default is PHYSICAL_STORAGE_BUFFER_QUALIFIER
      note := ifx it < notes.count then notes[it] else PHYSICAL_STORAGE_BUFFER_QUALIFIER;
      storageClass := GetStorageClassFromNote(note);

      newPointers[it].storageClass = storageClass;

      if (it == indirectionLevel - 1) {
         newPointers[indirectionLevel - 1].pointerTo = ConvertJaiTypeIfNecessary(tip.pointer_to, string.[]); // it can be an array of pointers
      } else {
         newPointers[it].pointerTo = *newPointers[it + 1];
      }
   }

   return *newPointers[0];
}

ConvertJaiTypeIfNecessary :: (type: *Type_Info, declarationNotes: [] *Code_Note) -> *Type_Info {
   notesAsString := NewArray(declarationNotes.count, string);

   for declarationNotes {
      notesAsString[it_index] = it.text;
   }

   return ConvertJaiTypeIfNecessary(type, notesAsString);
}

GetLocationString :: (node: *Code_Node) -> string #expand {
   if (node.location.enclosing_load != null) {
      return sprint("%:%.%-%.%", node.location.enclosing_load.fully_pathed_filename, node.l0, node.c0, node.l1, node.c1);
   } else {
      return sprint("%:%.%-%.%", "no_file", node.l0, node.c0, node.l1, node.c1);
   }
}

// general builder. builder for the whole functions block (the one that comes after "Types, variables and constants")
GenerateFunctions :: (data: *CompilationData, body: *Code_Procedure_Body, b: *BuilderType) {
   EnqueueIfNotVisited :: (item: *Code_Procedure_Header, caller := #scope_caller) #expand {
      contains := table_contains(*caller.visited, item);
      if (contains) return;

      Enqueue(*caller.frontier, item);
      TableAdd(*caller.visited, item, .{});
   }

   // entry function is handled seperately because its parameters define the general shader interface
   // so it actually has no parameters. other functions behave more normally
   {
      // entry function is always void?
      header := body.header;
      block := body.block;

      #if SPIRV_BUILDER_TYPE == .String {
         print_to_builder(b, "; main function\n");
      }

      WriteSingleInstruction(
         b,
         .Function,
         GetSSAId(data, .{ type = .Void }),
         GetSSAId(data, .{ type = .Function, function = header }),
         SpvFunctionControlMask.MaskNone,
         GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) #type () -> () })
      );

      // idk what to do with the label rn
      WriteSingleInstructionIfReachable(
         b,
         *data.isBlockReachable,
         .Label,
         GetNextSSAId(data)
      );

      //
      // not adding this function type to CompilationData.functions since entry function is handled seperately
      //    - apila, 04/04/26
      //

      functionBuilder: BuilderType;
      data.generalBuilder = b;

      assignment := MakeShaderDataPointerAssignmentStatement(data.shaderDataPointerVariableIdentifier.variable.declaration, data.shaderType);
      DetermineCodeNodeTypes(data, assignment);
      GenerateInstructions(data, assignment, b, *functionBuilder, header);

      GenerateInstructions(data, block, b, *functionBuilder, header);
      AppendAndStealBuffers(b, *functionBuilder);

      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Return);
      WriteSingleInstruction(b, .FunctionEnd);
   }

   frontier: Queue(*Code_Procedure_Header);
   visited: Table(*Code_Procedure_Header, struct {});

   found, firstLevelDependencies := table_find(*functionDependencyTable, body.header);
   assert(found);

   for firstLevelDependencies {
      EnqueueIfNotVisited(it);
   }

   while true {
      isDequeued, current := Dequeue(*frontier);
      if (!isDequeued) break;

      header := current;
      assert(current.body_or_null != null);
      block := current.body_or_null.block;

      returnTypeIdentifier := GetReturnTypeIdentifier(xx header.type);
      functionSpirvType := GetFunctionSpirvType(data, header);
      functionTypeIdentifier: Identifier = .{ type = ._Type, _type = functionSpirvType };

      #if SPIRV_BUILDER_TYPE == .String {
         print_to_builder(b, "\n; %\n", header.name);
      }

      WriteSingleInstruction(
         b,
         .Function,
         GetSSAId(data, returnTypeIdentifier),
         GetSSAId(data,  .{ type = .Function, function = header }),
         GetFunctionControl(header),
         GetSSAId(data, functionTypeIdentifier)
      );

      spirvArgumentIndex := 0;
      for header.arguments {
         if (table_contains(*data.arrayParameters, it)) continue; // the procedure uses the array variable (see BindArrayArguments)
         spirvType := functionSpirvType.argument_types[spirvArgumentIndex];
         spirvArgumentIndex += 1;
         variableSSAId := GetSSAId(data, .{ type = .Variable, variable.declaration = it });
         WriteSingleInstruction(
            b,
            .FunctionParameter,
            GetSSAId(data, .{ type = ._Type, _type = spirvType }),
            variableSSAId
         );
         NoteBufferPointerDeclaration(data, variableSSAId, spirvType, isParameter = true);

         // a pointer to a local (workgroup...) variable is not in a variable, the procedure uses it directly (see BindPointerArguments)
         if (table_contains(*data.pointerParameters, it))  table_set(*data.pointerValues, it, .{ ssaId = variableSSAId, spirvType = spirvType });
      }

      WriteSingleInstruction(
         b,
         .Label,
         GetNextSSAId(data)
      );

      // All OpVariable instructions in a function must be in the first block in the function
      // https://registry.khronos.org/SPIR-V/specs/unified1/SPIRV.html#LogicalLayout

      functionBuilder: BuilderType;

      // i need to have this flag per function
      // so i think it should be a parameter to GenerateInstructions rather than being stored in the CompilationData.
      //          - apila, 08/06/26
      data.isBlockReachable = true;
      data.pendingExitVariableSSAId = 0;
      data.generalBuilder = b;
      GenerateInstructions(data, block, b, *functionBuilder, header);
      AppendAndStealBuffers(b, *functionBuilder);

      if (header.returns.count == 0) {
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Return);
      }

      WriteSingleInstruction(b, .FunctionEnd);

      // enqueue next ones
      {
         found, dependeciesOfCurrent := table_find(*functionDependencyTable, current);
         assert(found);

         for dependeciesOfCurrent {
            EnqueueIfNotVisited(it);
         }
      }
   }
}

// the procedures are not inlined unless they are marked inline (F :: inline () {...}).
// the compilers usually inline every call, which blows up the size of the shader when a big procedure is called in many places.
GetFunctionControl :: (header: *Code_Procedure_Header) -> SpvFunctionControlMask {
   if (header.procedure_flags & .SYNTACTICALLY_MARKED_AS_INLINE_YES) return .InlineMask;
   return .DontInlineMask;
}

// i should be using the codeNodeTypes here in this function, in this "for tip.argument_types" block to get the type of "it".
// you know codeNodeTypes shouldnt belong to CompilationData, so when you make it global nd complete seperate pass from the CompileToSpirv
// use it directly here too.
//       - apila, 09/06/26
//
// i just passed the "data" for now Clueless.oO(for now).
//       - apila, 09/06/26
GetFunctionSpirvType :: (data: *CompilationData, header: *Code_Procedure_Header) -> *Type_Info_Procedure {
   assert(header.type.type == .PROCEDURE);
   tip := cast(*Type_Info_Procedure) header.type;

   result := New(Type_Info_Procedure);
   result.runtime_size = tip.runtime_size;
   result.type = tip.type;

   // a parameter that is given an array that cant be viewed is not a parameter of the spirv function (see BindArrayArguments)
   argumentTypes: [..] *Type_Info;
   for header.arguments {
      if (table_contains(*data.arrayParameters, it)) continue;
      argumentType := GetNodeType(it);

      // a pointer to a local (workgroup...) variable is passed as it is (see BindPointerArguments)
      if (table_contains(*data.pointerParameters, it)) {
         array_add(*argumentTypes, argumentType);
      } else if (IsSmallArgument(argumentType)) {
         array_add(*argumentTypes, GetPointerType(argumentType, .Function));
      } else {
         array_add(*argumentTypes, argumentType);
      }
   }
   result.argument_types = argumentTypes;

   // the spirv return type: pointers are converted and more than one value is a struct (see GetReturnTypeIdentifier)
   returnTypeIdentifier := GetReturnTypeIdentifier(tip);
   if (returnTypeIdentifier.type != .Void) {
      result.return_types = NewArray(1, *Type_Info);
      result.return_types[0] = returnTypeIdentifier._type;
   }
   result.procedure_flags = tip.procedure_flags;

   return result;
}

GenerateInstructionsData :: struct {
   // i need this mostly for literals. but then i needed it for implicit jai broadcasts. then i also need this for decorationless struct copies and shit.       - apila, 08/06/26
   spirvShouldHaveBeenType:                     *Type_Info;
   isLValue:                                    bool     = false; // maybe i should have two functions GenerateAddress and GenerateExpression instead of single GenerateInstructions function and a lvalue boolean like this. idk man. - apila, 15/04/26
   accessChainBaseArrayElementTypeIfImageHeap:  *TypeInfoImage;
   isPointerArgument:                           bool     = false; // the argument of a pointer parameter of a macro or a procedure, it can point to a local variable (see PointerValue and BindPointerArguments)
}

// traverse AST and output the generated spirv.
// returns ssaId if the "node" is something that has an id, if not then output is ignored.
// function is to be appended to general.
// the Identifier returned doesnt always make sense if the thing returned doesnt have an identifier. for example result of an addition operation. use ssaId instead
// lValueOut: if additionalData.isLValue is false, the lvalue is returned via this pointer. if additionalData.isLValue is true then it is returned by the function
// the return of GenerateInstructions and of the procedures it calls for each kind of node (they have the same parameters).
// i need this because jai does allow upcasting if data is not lost without an explicit cast, but this is not allowed in spirv:
//    q: u8;
//    w: s32;
//    w = q; // this is fine. since all of the values of u8 can fit in s32. but not fine in spirv. in spirv, types has to match
//
// and this situation may appear anywhere. in a function call, struct literal, assignment (as above)...
//                - apila, 06/06/26
//
// this return only deals with:
//    return value of GenerateInstructions.
//    spirvType out variable.
// the rest of the out variables, the caller needs to manage.
//
// if you pass "ssaIdSpirvType = null", then it means you don't care, and if the caller of GenerateInstructions also doesn't care then it is fine
// otherwise it is not fine you must care too. this is what the assertion does.
//
// the macros read the variables of the caller into locals first (additionalData := caller.additionalData; additionalData.x) instead of caller.additionalData.x.
// that was a workaround for jai beta 0.3.001, where a member of a variable reached through a scope was read at the wrong offset (caller.v.x gave the first member of v).
// it is fixed in 0.3.002, caller.v.x can be used now.
//
RETURN :: (ssaId: SSAId, ssaIdSpirvType: *Type_Info, caller := #scope_caller) #expand {
   additionalData := caller.additionalData;
   shouldHaveBeenType := additionalData.spirvShouldHaveBeenType;
   spirvType := caller.spirvType;

   resultSSAId: SSAId;
   resultSpirvType: *Type_Info;

   if (shouldHaveBeenType != null) {
      assert(ssaIdSpirvType != null);
   }

   if (spirvType != null) {
      assert(ssaIdSpirvType != null);
   }

   if (shouldHaveBeenType != null && !CompareType(shouldHaveBeenType, ssaIdSpirvType)) {
      resultSpirvType = shouldHaveBeenType;
      resultSSAId = ConvertValue(caller.data, caller.function, ssaId, ssaIdSpirvType, resultSpirvType, caller.node);
   } else {
      resultSSAId = ssaId;
      resultSpirvType = ssaIdSpirvType;
   }

   if (spirvType != null) spirvType.* = resultSpirvType;
   return,invoker resultSSAId;
}

GenerateInstructions :: (data: *CompilationData, node: *Code_Node, general_: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData = .{}, lValueOut: *SSAId = null, spirvType: **Type_Info = null, lValueOutSpirvType: **Type_Info = null, identifierOut: *Identifier = null) -> SSAId {
   if (IsScopeAccess(node)) return GenerateInstructions(data, SkipScopeAccess(node), general_, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

   outerNode := compilingNode;
   compilingNode = node; // see ReportFailedAssertion
   defer compilingNode = outerNode;

   general := ifx general_ != null then general_ else data.generalBuilder;
   assert(general != null);


   // constant expressions become spirv constants (see EvaluateConstant). the constant is created in the type the caller wants if it is a scalar, so no conversion is needed.
   if (!additionalData.isLValue && (node.kind == .IDENT || node.kind == .UNARY_OPERATOR || node.kind == .BINARY_OPERATOR || node.kind == .CAST || node.kind == .TYPE_QUERY)) {
      value, isConstant := EvaluateConstant(data, node);
      if (isConstant) {
         constantType := additionalData.spirvShouldHaveBeenType;
         identifier, ok := ConstantToIdentifier(value, constantType);
         if (!ok) {
            constantType = GetNodeType(node);
            identifier, ok = ConstantToIdentifier(value, constantType);
         }

         if (ok) {
            if (identifierOut != null) identifierOut.* = identifier;
            RETURN(GetSSAId(data, identifier), constantType);
         }
      }
   }

   // the value of an ifx without then, it is already evaluated (see GetImplicitThen)
   if (data.implicitThenValues.count > 0 && !additionalData.isLValue && lValueOut == null) {
      implicitThen := table_find_pointer(*data.implicitThenValues, node);
      if (implicitThen != null) {
         implicitThen.isUsed = true;
         RETURN(implicitThen.ssaId, implicitThen.spirvType);
      }
   }

   //
   // is there a way to trigger jai compiler on some of the code nodes?
   // like for example if there is a #run inside the shader code i want to let jai do the #run and return me the result of it
   // and i will bake that result into the spirv byte code.
   // or #bake what i want from jai is that i want jai to give me the ast of the new function with the baked arguments.
   // are those even possible? idk
   // or polymorphic procedures. is there a way to get the ast of polymorhped procedure?
   // or is there a way to get the result of type_info or is_constant?
   //
   // i think there should be a way to get the values in a metaprogram since they are compile time constants
   // there has to be a point where their values are calculated. the thing is how can i get that value from the compiler
   //
   //             - apila, 02/04/26
   //
   if #complete node.kind == {
      case .UNINITIALIZED;                #through;
      case .CONTEXT;                      #through;
      case .DIRECTIVE_BYTES;              #through;
      case .ASM;                          #through;
      case .DIRECTIVE_BAKE;               #through;
      case .DIRECTIVE_LIBRARY;            #through;
      case .DIRECTIVE_MODIFY;             #through;
      case .EXPRESSION_QUERY;             #through;
      case .PUSH_CONTEXT;                 #through;
      case .DIRECTIVE_LOCATION;           #through;
      case .DIRECTIVE_MODULE_PARAMETERS;  #through;
      case .DIRECTIVE_SET_SCOPE;          #through;
      case .TAGGED_UNION_BINDING;         #through;
      case .DIRECTIVE_ADD_CONTEXT;        #through;
      case .DIRECTIVE_CONTEXT_TYPE;
         assert(false, "% is not supported in a shader. loc: %", DescribeNodeKind(node.kind), GetLocationString(node));

      case .PROCEDURE_HEADER;          #through;
      case .MAKE_VARARGS;              #through;
      case .DIRECTIVE_THIS;            #through;
      case .DIRECTIVE_LOAD;            #through;
      case .DIRECTIVE_CODE;            #through;
      case .NOTE;                      #through;
      case .DIRECTIVE_COMPILE_TIME;    #through;
      case .PLACEHOLDER;               #through;
      case .DIRECTIVE_WILDCARD;        #through;
      case .RESOLVED_OVERLOAD;
         assert(false, "% is not supported in a shader. loc: %", DescribeNodeKind(node.kind), GetLocationString(node));

      case .EXTRACT;
         return GenerateExtract(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .DIRECTIVE_RUN;
         assert(false, "do the #run outside the shader procedure to let jai compiler #run it. this compiler doesnt have #run");

      case .DIRECTIVE_POKE_NAME;
         assert(false, "idk what this directive is");

      case .DIRECTIVE_IMPORT;
         return 0; // i think i should skip? idk maybe

      // #scope_bind(iterators)(it, it_index) in a for_expansion. the code that uses it and it_index refers to the declarations in the macro, the binding generates nothing
      case .DIRECTIVE_BIND_SCOPE;
         return 0;

      // a scope is only known at compile time, it is not a value. the declarations of scopes are not generated (they are constant) and scope.x is x (see IsScopeAccess)
      case .DIRECTIVE_GET_SCOPE;
         assert(false, "a scope is not a value. loc: %", GetLocationString(node));

      case .TYPE_QUERY;
         // size_of is a constant, it is handled at the start of this function. type_info and initializer_of are not supported (see DetermineCodeNodeTypes)
         assert(false, "unreachable. loc: %", GetLocationString(node));

      //
      // a defer is not generated where it is, it is pushed and its block is generated at every exit of the scope it is in (in reverse order):
      //    - the end of the block (see the .BLOCK case)
      //    - return (all the defers of the function, or of the macro)
      //    - break and continue (the defers inside the loop)
      // in a macro, defer,scope(caller) (and the old `defer) is for the scope the macro is called from, see GenerateMacroStatement.
      //
      case .DEFER;
         cd := cast(*Code_Defer) node;
         assert(cd.scope_argument == null, "defer,scope(s) is only supported in the top level of a macro, with s the scope the macro is called from (a parameter like caller := #scope_caller). loc: %", GetLocationString(node));
         array_add(*data.deferStack, cd);
         return 0;

      // the members are accessed through the expression where they are used (see GetUsingAccess). using x: T; declares x.
      // using Macro(); where the macro returns a scope: the macro is expanded here, the names in the scope are its variables.
      case .USING;
         cu := cast(*Code_Using) node;
         if (cu.expression.kind == .DECLARATION || IsMacroCall(cu.expression)) GenerateInstructions(data, cu.expression, general, function, currentFunction);

         // see EvaluateUsingBaseOnce
         hasVariables, variables := table_find(*data.usingVariables, cu);
         if (hasVariables) for variables  GenerateInstructions(data, it, general, function, currentFunction);
         return 0;

      // the compiler gives the code that is inserted. it is not a scope, the declarations in it are in the enclosing scope.
      case .DIRECTIVE_INSERT;
         return GenerateDirectiveInsert(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .DIRECTIVE_PROCEDURE_NAME;
         assert(false, "read the comment above");

      case .DIRECTIVE_EXISTS;
         assert(false, "read the comment above");

      case .DIRECTIVE_OVERLAY;
         assert(false, "i guess i should never see this. the parsing of structs is done through Type_Info, not through code nodes");

      // a block is a scope, its defers run at its end
      case .BLOCK;
         return GenerateBlock(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      // i think im dumb.
      // i dont need to do any of the int literal bit size additional data thingies.
      // jai already provides it dumbass. Type_Info.runtime_size. for some reason i thought it doesnt work with literals.
      // it does. it even works from int to float. so no need any of the autoCastFromIntToFloat either.
      //    f: f32x4;
      //    f.x = 5;
      //          |
      //         type of this literal is float.
      //
      // so everything works fine. i dont need to do anything except to use data that jai already provides.
      //
      // wrong.
      // this doesnt work with struct literals:
      //    f: f32x4;
      //    f = .{ 1, 2, 3, 4 };
      //
      // all off the 1, 2, 3, 4 gets reported as 64bit integer.
      //
      // yea the above thing is kaputt. what you need to do is:
      // pass the "literal should have been type" and in whatever form jai stored it cast/convert from there to the "literal should have been type"
      // because the form jai reports is not consistent.
      //    - apila, 06/05/26
      case .LITERAL;
         return GenerateLiteral(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .IDENT;
         return GenerateIdent(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .UNARY_OPERATOR;
         return GenerateUnaryOperator(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .BINARY_OPERATOR;
         return GenerateBinaryOperator(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .PROCEDURE_BODY;
      case .PROCEDURE_CALL;
         return GenerateProcedureCall(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .LOOP_CONTROL;
         return GenerateLoopControl(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .WHILE;
         return GenerateWhile(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .IF;
         return GenerateIf(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .CASE;

      case .RETURN;
         return GenerateReturn(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      //
      // ranges (inclusive):
      //    it := start;            (end for "for <")
      //    while it <= end {       (it >= start for "for <")
      //       ...
      //       continue:  it += 1;     (it -= 1 for "for <")
      //    }
      //
      // arrays:
      //    it_index := 0;          (count - 1 for "for <")
      //    while it_index < count {    (it_index >= 0 for "for <")
      //       it := array[it_index];
      //       ...
      //       continue:  it_index += 1;     (it_index -= 1 for "for <")
      //    }
      //
      case .FOR;
         return GenerateFor(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .TYPE_DEFINITION;
      case .TYPE_INSTANTIATION;
      case .ENUM;
      case .STRUCT;
      case .COMMA_SEPARATED_ARGUMENTS;
      case .DECLARATION;
         return GenerateDeclaration(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .CAST;
         return GenerateCast(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

      case .DIRECTIVE_THROUGH;

      //
      //    a, b := F();      the call is generated, then the declarations. their values are Code_Extracts of the call (see the .EXTRACT case)
      //    a, b := x, y;     the declarations, their values are Code_Extracts of x, y
      //    a, b = b, a;      all the values are generated before they are stored. a, b += x, y; too
      //
      case .COMPOUND_DECLARATION;
         return GenerateCompoundDeclaration(data, node, general, function, currentFunction, additionalData, lValueOut, spirvType, lValueOutSpirvType, identifierOut);

   }

   assert(false, "didnt return!, node.kind: %, loc: %", node.kind, node.location);
   return 696969;
}

GenerateExtract :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   ce := cast(*Code_Extract) node;

   // a value of a compound declaration: a, b := F();  or  a, b := x, y;
   if (ce.from != null) {
      if (ce.from.kind == .COMMA_SEPARATED_ARGUMENTS) {
         valueNode := (cast(*Code_Comma_Separated_Arguments) ce.from).arguments[ce.index].node;
         valueSpirvType: *Type_Info;
         valueSSAId := GenerateInstructions(data, valueNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetNodeType(node) }, spirvType = *valueSpirvType);
         RETURN(valueSSAId, valueSpirvType);
      }

      // a, b: s32 = x;
      if (ce.from.kind != .PROCEDURE_CALL) {
         assert(!ContainsCall(ce.from), "giving more than one variable the value of an expression that has a call is not supported. loc: %", GetLocationString(node));
         valueSpirvType: *Type_Info;
         valueSSAId := GenerateInstructions(data, ce.from, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetNodeType(node) }, spirvType = *valueSpirvType);
         RETURN(valueSSAId, valueSpirvType);
      }

      found, structSSAId := table_find(*data.multipleReturnValues, cast(*Code_Procedure_Call) ce.from);
      assert(found, "the call is not generated before its values are used. loc: %", GetLocationString(node));

      valueType := GetNodeType(node);
      valueSSAId := EmitCompositeExtract(data, function, .{ type = ._Type, _type = valueType }, structSSAId, .[ce.index]);
      RETURN(valueSSAId, valueType);
   }

   argument := GetMacroExpansionArgument(data, ce.index);
   // An Extract is the compiler's placeholder for a macro argument.
   // Generate the original call argument with its own type first; the
   // expansion site applies its conversion after substitution.
   argumentSpirvType: *Type_Info;
   argumentSSAId := GenerateInstructions(data, argument, general, function, currentFunction, .{ isPointerArgument = additionalData.isPointerArgument }, spirvType = *argumentSpirvType);
   assert(argumentSpirvType != null, "macro argument has no SPIR-V type");
   RETURN(argumentSSAId, argumentSpirvType);
}

GenerateDirectiveInsert :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cdi := cast(*Code_Directive_Insert) node;
   assert(cdi.expansion != null, "the compiler didnt give the expansion of #insert. loc: %", GetLocationString(node));

   // the break and continue in the inserted code are generated as they are, as a break or continue of the loop they are in.
   // a replacement that is something else is not supported. (the expansion has the break, not the replacement)
   IsPlainLoopControl :: (replacement: *Code_Node, controlType: type_of(Code_Loop_Control.control_type)) -> bool {
      if (replacement == null) return true;
      if (replacement.kind != .LOOP_CONTROL) return false;
      clc := cast(*Code_Loop_Control) replacement;
      return clc.control_type == controlType && clc.target_ident == null;
   }
   assert(IsPlainLoopControl(cdi.break_replacement, .BREAK) && IsPlainLoopControl(cdi.continue_replacement, .CONTINUE) && cdi.remove_replacement == null,
          "#insert with break, continue or remove replaced by something other than break or continue is not supported. loc: %", GetLocationString(node));

   // a return in the inserted code returns from where the code was written (see GetInsertReturnDepth)
   array_add(*data.returnDepths, GetInsertReturnDepth(data, cdi.expression));
   defer data.returnDepths.count -= 1;

   // the declarations of the inserted code are in the enclosing scope, but its defers run at the end of the insert (like jai)
   if (cdi.expansion.kind == .BLOCK) {
      deferBase := data.deferStack.count;
      for (cast(*Code_Block) cdi.expansion).statements {
         if (!data.isBlockReachable) break; // see GenerateBlock
         GenerateInstructions(data, it, general, function, currentFunction);
      }

      if (data.isBlockReachable) GenerateDefers(data, deferBase, general, function, currentFunction);
      data.deferStack.count = deferBase;
      return 0;
   }

   // an expression
   insertSpirvType: *Type_Info;
   insertSSAId := GenerateInstructions(data, cdi.expansion, general, function, currentFunction, additionalData, lValueOut, *insertSpirvType, lValueOutSpirvType, identifierOut);
   RETURN(insertSSAId, insertSpirvType);
}

GenerateBlock :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cb := cast(*Code_Block)node;
   deferBase := data.deferStack.count;

   for cb.statements {
      // after a return, break or continue the rest of the block is dead (jai has no labels to jump into it).
      // generating it anyway would write the blocks of its loops and ifs while the instructions before them were dropped.
      if (!data.isBlockReachable) break;
      GenerateInstructions(data, it, general, function, currentFunction);
   }

   // the exits out of the block already ran its defers
   if (data.isBlockReachable) GenerateDefers(data, deferBase, general, function, currentFunction);
   data.deferStack.count = deferBase;
   return 0;
}

GenerateLiteral :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cl := cast(*Code_Literal) node;

   type := GetNodeType(node);

   if cl.value_type == {
      case .NUMBER;
         assert(additionalData.spirvShouldHaveBeenType != null, "loc: %", GetLocationString(node));

         // the values of enums are integer literals of the type of the enum
         type = UnwindEnum(type);
         AssertNotDistinctType(additionalData.spirvShouldHaveBeenType, node);
         shouldHaveBeenType := UnwindEnum(UnwindVariantsUpToDistinct(additionalData.spirvShouldHaveBeenType));

         // number literals inside untyped struct literals have no type (void). the value is stored as float64 or s64 depending on the flags.
         if (type.type != .INTEGER && type.type != .FLOAT) {
            type = ifx cl.value_flags & .FLOAT then cast(*Type_Info) float64 else cast(*Type_Info) s64;
         }

         if (type.type == .FLOAT) {
            // jai doesnt allow casting from float to int so shouldHaveBeenType must also be float
            assert(shouldHaveBeenType.type == .FLOAT, "type: %, loc: %", shouldHaveBeenType.*, GetLocationString(node));

            identifier := FloatLiteralIdentifier(cl._float64, shouldHaveBeenType.runtime_size * 8);
            if (identifierOut != null) identifierOut.* = identifier;
            RETURN(GetSSAId(data, identifier), shouldHaveBeenType);
         } else if (type.type == .INTEGER) {
            assert(type.runtime_size == 1 || type.runtime_size == 2 || type.runtime_size == 4 || type.runtime_size == 8, "type.runtime_size: %, not implemented yet!", type.runtime_size);
            tii := cast(*Type_Info_Integer) type;
            identifier: Identifier;

            if (shouldHaveBeenType.type == .INTEGER) {
               // integer to integer

               tiiShouldHaveBeen := cast(*Type_Info_Integer) shouldHaveBeenType;
               BYTE_SIZE :: 8;
               identifier = .{ type = .IntLiteral, intLiteral = .{ bitSize = shouldHaveBeenType.runtime_size * BYTE_SIZE, unsigned = !tiiShouldHaveBeen.signed } };

               if (tii.signed) {
                  if (tiiShouldHaveBeen.signed) {
                     // s64 to s64
                     identifier.intLiteral.value._s64 = cl._s64;
                  } else {
                     // s64 to u64
                     identifier.intLiteral.value._u64 = xx cl._s64;
                  }
               } else {
                  if (tiiShouldHaveBeen.signed) {
                     // u64 to s64
                     identifier.intLiteral.value._s64 = xx cl._u64;
                  } else {
                     // u64 to u64
                     identifier.intLiteral.value._u64 = cl._u64;
                  }
               }
            } else if (shouldHaveBeenType.type == .FLOAT) {
               // integer to float

               value := ifx tii.signed then cast(float64) cl._s64 else cast(float64) cl._u64;
               identifier = FloatLiteralIdentifier(value, shouldHaveBeenType.runtime_size * 8);
            } else {
               assert(false, "an integer literal cant be of type %. (an operator procedure cant be used either, the jai compiler doesnt tell the metaprogram which one is called. call a procedure instead). loc: %", TypeName(additionalData.spirvShouldHaveBeenType), GetLocationString(node));
            }

            if (identifierOut != null) identifierOut.* = identifier;
            RETURN(GetSSAId(data, identifier), additionalData.spirvShouldHaveBeenType);
         } else {
            assert(false, "type: %, loc: %", type.type, GetLocationString(node));
         }

      case .STRUCT;
         type := GetNodeType(node);
         AssertStructLiteralHasType(data, cl, additionalData.spirvShouldHaveBeenType);

         tis := cast(*Type_Info_Struct) type;
         if (IsUnion(tis)) {
            unionSSAId, unionIdentifier := GenerateUnionLiteral(data, cl, type, general, function, currentFunction);
            if (identifierOut != null) identifierOut.* = unionIdentifier;
            RETURN(unionSSAId, type);
         }

         if (HasOverlayArguments(cl, tis) && !IsStructLiteralConstant(data, cl)) {
            literalSSAId := GenerateVectorLiteralWithOverlays(data, cl, tis, general, function, currentFunction);
            RETURN(literalSSAId, type);
         }

         memberExpressions := GetStructLiteralMemberExpressions(data, cl, tis);
         for memberExpressions {
            if (it == null) AssertUnionDefaultsInLiteral(data, general, function, currentFunction, GetStructMembers(tis)[it_index].type, node);
         }

         isConstant := !ContainsBufferPointer(type) && IsStructLiteralConstant(data, cl);
         if (isConstant) {
            identifier: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = type } };
            identifier.compositeLiteral.arguments = NewArray(memberExpressions.count, *Identifier);

            for memberExpressions {
               shouldHaveBeenType := ConvertJaiTypeIfNecessary(GetStructMembers(tis)[it_index].type, GetStructMembers(tis)[it_index].notes);
               argumentIdentifier: Identifier;

               if (it == null) {
                  argumentIdentifier = GetDefaultValueIdentifier(data, general, function, currentFunction, shouldHaveBeenType);
               } else {
                  argumentNodeType := GetNodeType(it);

                  _ := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = shouldHaveBeenType }, identifierOut = *argumentIdentifier);
                  assert(argumentIdentifier.type != .Invalid, "struct: %, index: %, loc: %:%", tis.name, it_index, node.c0, node.l0);
               }

               heapCopy := New(Identifier);
               heapCopy.* = argumentIdentifier;
               identifier.compositeLiteral.arguments[it_index] = heapCopy;
            }

            if (identifierOut != null) identifierOut.* = identifier;
            RETURN(GetSSAId(data, identifier), type);
         } else {
            // like jai, the values are evaluated in the order they are written: .{ b = F(), a = G() } calls F first. then the default values of the members that are not given.
            values := NewArray(memberExpressions.count, SSAId,, temp);
            valueTypes := NewArray(memberExpressions.count, *Type_Info,, temp);
            for memberIndex: GetStructLiteralEvaluationOrder(cl, memberExpressions) {
               expression := memberExpressions[memberIndex];
               shouldHaveBeenType := ConvertJaiTypeIfNecessary(GetStructMembers(tis)[memberIndex].type, GetStructMembers(tis)[memberIndex].notes);
               valueTypes[memberIndex] = shouldHaveBeenType;

               if (expression == null) {
                  values[memberIndex] = GenerateDefaultValueWithPointers(data, general, function, currentFunction, shouldHaveBeenType);
               } else {
                  values[memberIndex] = GenerateInstructions(data, expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = shouldHaveBeenType });
               }
            }

            // a vector is made of bools, a struct is not (see GetMemoryType)
            resultSSAId := ifx IsNumericVector(type) then EmitValue(data, function, .CompositeConstruct, type, ..values) else EmitStructOrArray(data, function, type, values, valueTypes);
            RETURN(resultSSAId, type);
         }

      // s32.[1, 2, 3]. like struct literals it is a constant if all of the elements are constants
      case .ARRAY; {
         arrayType := type;
         if (arrayType.type != .ARRAY && additionalData.spirvShouldHaveBeenType != null) arrayType = GetDecoratedType(additionalData.spirvShouldHaveBeenType);
         assert(arrayType.type == .ARRAY && (cast(*Type_Info_Array) arrayType).array_type == .FIXED, "the type of the array literal is not known. loc: %", GetLocationString(node));

         tia := cast(*Type_Info_Array) arrayType;
         elements := cl.array_literal_info.array_members;
         assert(elements.count == tia.array_count, "loc: %", GetLocationString(node));

         isConstant := !ContainsBufferPointer(tia);
         for elements {
            if (it.kind == .LITERAL && (cast(*Code_Literal) it).value_type == .STRUCT) {
               AssertStructLiteralHasType(data, cast(*Code_Literal) it, tia.element_type);
               if (!IsStructLiteralConstant(data, cast(*Code_Literal) it)) isConstant = false;
            } else {
               _, isConstantElement := EvaluateConstant(data, it);
               if (!isConstantElement) isConstant = false;
            }
         }

         if (isConstant) {
            identifier: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = tia } };
            identifier.compositeLiteral.arguments = NewArray(elements.count, *Identifier);

            for elements {
               element := New(Identifier);
               _ := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = tia.element_type }, identifierOut = element);
               assert(element.type != .Invalid, "loc: %", GetLocationString(it));
               identifier.compositeLiteral.arguments[it_index] = element;
            }

            if (identifierOut != null) identifierOut.* = identifier;
            RETURN(GetSSAId(data, identifier), tia);
         }

         values := NewArray(elements.count, SSAId);
         valueTypes := NewArray(elements.count, *Type_Info);
         for elements {
            valueTypes[it_index] = tia.element_type;
            values[it_index] = GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = tia.element_type });
         }
         resultSSAId := EmitStructOrArray(data, function, tia, values, valueTypes);
         RETURN(resultSSAId, tia);
      }

      case .BOOLEAN; {
         identifier: Identifier = .{ type = .BoolLiteral };
         identifier.boolLiteral = cl._u64 != 0;

         if (identifierOut != null) identifierOut.* = identifier;
         RETURN(GetSSAId(data, identifier), type);
      }

      // null. it is the address 0 converted to the pointer type that is wanted.
      case .POINTER; {
         pointerType := type;
         if (additionalData.spirvShouldHaveBeenType != null && additionalData.spirvShouldHaveBeenType.type == TYPE_INFO_POINTER_TAG) pointerType = additionalData.spirvShouldHaveBeenType;
         assert(pointerType.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) pointerType).storageClass == .PhysicalStorageBuffer, "null can only be a PhysicalStorageBuffer pointer. loc: %", GetLocationString(node));

         resultSSAId := GetNextSSAId(data);
         zeroSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = 0, bitSize = 64 } });
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ConvertUToPtr, GetSSAId(data, .{ type = ._Type, _type = pointerType }), resultSSAId, zeroSSAId);
         RETURN(resultSSAId, pointerType);
      }

      case .STRING;
         assert(false, "spirv has no strings. a string can only be the format of % (a literal or a constant). loc: %", DEBUG_PRINT_FUNCTION_NAME, GetLocationString(node));

      case; assert(false, "cl.value_type: %\n", cl.value_type);
   }

   assert(false, "didnt return!, node.kind: %, loc: %", node.kind, node.location);
   return 696969;
}

GenerateIdent :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   ci := cast(*Code_Ident) node;

   // a member reached through using
   isUsingAccess, usingAccess := table_find(*data.usingAccesses, ci);
   if (isUsingAccess) {
      accessSpirvType: *Type_Info;
      accessSSAId := GenerateInstructions(data, usingAccess, general, function, currentFunction, additionalData, lValueOut, *accessSpirvType, lValueOutSpirvType, identifierOut);
      RETURN(accessSSAId, accessSpirvType);
   }

   // the it of a for * loop or a macro or procedure parameter that is a pointer to a local, payload or workgroup variable, see PointerValue
   isPointerValue, pointerValue := table_find(*data.pointerValues, ci.resolved_declaration);
   if (isPointerValue) {
      assert(!additionalData.isLValue, "% cant be assigned (it is the it of a for * loop, or a macro or procedure parameter that points to a local, payload or workgroup variable which spirv doesnt allow to store). loc: %", ci.name, GetLocationString(node));
      RETURN(pointerValue.ssaId, pointerValue.spirvType);
   }

   // the array a for loop iterates, see LoopBase
   isLoopBase, loopBase := table_find(*data.loopBases, ci.resolved_declaration);
   if (isLoopBase) {
      baseType := GetNodeType(node);
      pointerType := GetPointerType(baseType, loopBase.storageClass);
      if (additionalData.isLValue) RETURN(loopBase.addressSSAId, pointerType);

      valueSSAId := Load(data, function, .{ type = ._Type, _type = baseType }, loopBase.addressSSAId, loopBase.storageClass);
      if (lValueOutSpirvType != null) lValueOutSpirvType.* = pointerType;
      if (lValueOut != null)           lValueOut.* = loopBase.addressSSAId;
      RETURN(valueSSAId, baseType);
   }

   // if it is constant global variable like PI then what do i do?
   // i think i should evaluate its value and the identifier type would be either .IntLiteral or .FloatLiteral or .CompositeLiteral or .BoolLiteral.
   // so constant variable doesnt exists at runtime.
   // i guess that would work Clueless.oO(surely thats fine).
   //             - apila, 08/06/26
   declaration := ci.resolved_declaration;
   if (declaration.flags & .IS_CONSTANT) {
      // numbers are handled at the start of this function (see EvaluateConstant). this is for struct literals, which are OpConstantComposite if all of their members are constants,
      // and for constants that this compiler cant evaluate (vector arithmetic for example), their instructions are generated where they are used.
      // X :: Macro(); the macro is expanded where X is declared, not where it is used
      valueNode := declaration.expression;
      if (IsMacroCall(valueNode)) valueNode = GetMacroConstantValue(cast(*Code_Procedure_Call) valueNode);

      constantType := ConvertJaiTypeIfNecessary(declaration.type, string.[]);
      identifier: Identifier;
      identifierSSAId := GenerateInstructions(data, valueNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = constantType }, identifierOut = *identifier);

      if (identifierOut != null) identifierOut.* = identifier;
      RETURN(identifierSSAId, constantType);
   }

   variableIdentifier := GetVariableIdentifier(data, ci);
   variableSSAId := GetSSAId(data, variableIdentifier);
   variableName := GetVariableName(variableIdentifier);
   variableStorageClass := GetVariableStorageClass(data, variableIdentifier);

   found, variableType := table_find(*data.codeNodeTypes, node);
   if (!found)  assert(false, "the identifier has no type. declaration: %, ident: %", GetLocationString(declaration), GetLocationString(ci));

   builtinIndex := GetBuiltinVariableIndex(variableIdentifier);
   if (builtinIndex != -1) {
      if (additionalData.isLValue || lValueOut != null) {
         assert(variableStorageClass != .Input, "% is an input of the shader, it cant be assigned. loc: %", ci.name, GetLocationString(node));
      }

      // the sample masks are arrays of one u32 in spirv
      if (BUILTIN_VARIABLES[builtinIndex].builtIn == .SampleMask) {
         zeroSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = 0, bitSize = 32 } });
         variableSSAId = EmitAccessChain(data, function, GetPointerTypeIdentifier(variableType, variableStorageClass), variableSSAId, .[zeroSSAId]);
      }
   }

   if (IsByValueParameter(data, declaration, variableType)) {
      assert(!additionalData.isLValue, "immutable function parameter cant be lvalue");

      if (identifierOut != null) identifierOut.* = variableIdentifier;
      RETURN(variableSSAId, variableType);
   }

   if (additionalData.isLValue) {
      if (identifierOut != null) identifierOut.* = variableIdentifier;
      RETURN(variableSSAId, GetPointerType(variableType, variableStorageClass));
   }

   variableTypeIdentifier: Identifier = .{ type = ._Type, _type = variableType };
   deferencedSSAId := Load(data, function, variableTypeIdentifier, variableSSAId, variableStorageClass);

   if (lValueOutSpirvType != null)  lValueOutSpirvType.* = GetPointerType(variableType, variableStorageClass);
   if (lValueOut != null)           lValueOut.* = variableSSAId;
   RETURN(deferencedSSAId, variableType);
}

GenerateUnaryOperator :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cuo := cast(*Code_Unary_Operator) node;
   subexpressionType := GetNodeType(cuo.subexpression);
   cuoType := GetNodeType(cuo);

   resultSSAId := GetNextSSAId(data);
   if cuo.operator_type == {
      case .POINTER_DEREFERENCE; #through;
      case .POSTFIX_DEREFERENCE; {
         assert(subexpressionType.type == TYPE_INFO_POINTER_TAG, "can only derefence a pointer!");

         tip := cast(*TypeInfoPointer) subexpressionType;

         subexpressionSpirvType: *Type_Info;
         subexpressionSSAId := GenerateInstructions(data, cuo.subexpression, general, function, currentFunction, spirvType = *subexpressionSpirvType);
         assert(subexpressionSpirvType != null, "loc: %", GetLocationString(node));

         if (additionalData.isLValue) {
            RETURN(subexpressionSSAId, subexpressionSpirvType);
         }

         derefencedSSAId := Load(
            data,
            function,
            .{ type = ._Type, _type = cuoType },
            subexpressionSSAId,
            tip.storageClass,
         );

         if (lValueOutSpirvType != null) lValueOutSpirvType.* = subexpressionSpirvType;
         if (lValueOut != null) lValueOut.* = subexpressionSSAId;
         RETURN(derefencedSSAId, cuoType);
      }

      case #char "*"; {
         assert(!additionalData.isLValue, "cant be lvalue");

         // having a pointer to a pointer thats in Function storage class is illegal in spirv:
         //    a: int;
         //    p := *a;
         // is illegal since the storage class of "a" is Function (assuming it is a local function variable). and i do not verify the usage of this. i probably should tho.
         // man spirv sucks. as far as i know amd instruction set supports flat addressing which eliminates all this worry about storage class bullshit.
         // if hardware can handle it what am i worrying about. we need new spirv extension "Flat Addressing Model". spirv is hiding a capability that hardware natively supports.
         // this issue kinda related: https://github.com/KhronosGroup/Vulkan-Docs/issues/1963
         //
         //       - apila, 29/05/26
         subexpressionLValueSpirvType: *Type_Info;
         subexpressionLValueSSAId := GenerateInstructions(data, cuo.subexpression, general, function, currentFunction, .{ isLValue = true }, spirvType = *subexpressionLValueSpirvType);
         assert(subexpressionLValueSpirvType != null);
         assert(subexpressionLValueSpirvType.type == TYPE_INFO_POINTER_TAG);

         // RayPayloadKHR is allowed because TraceRay takes the address of the payload. it only uses it to know which payload variable to use.
         // Workgroup is allowed for the atomics and for pointer parameters. (a workgroup pointer cant be stored, DoCast checks the storage classes)
         // TaskPayloadWorkgroupEXT is allowed for the same reasons and because EmitMeshTasks takes the address of the payload.
         // Function (a local variable) is allowed as the argument of a pointer parameter of a macro or a procedure: it is never stored (see PointerValue and BindPointerArguments).
         storageClass := subexpressionLValueSpirvType.(*TypeInfoPointer).storageClass;
         isRayQuery := storageClass == .Function && IsRayQueryOrHitObject((cast(*TypeInfoPointer) subexpressionLValueSpirvType).pointerTo);
         isLocalArgument := storageClass == .Function && additionalData.isPointerArgument;
         assert(storageClass == .PhysicalStorageBuffer || storageClass == .RayPayloadKHR || storageClass == .Workgroup || storageClass == .TaskPayloadWorkgroupEXT || storageClass == .CallableDataKHR || storageClass == .HitObjectAttributeEXT || isRayQuery || isLocalArgument, "taking the address of something in % storage class is not allowed in spirv (for example a local variable). only memory reached through a pointer (PhysicalStorageBuffer) can be addressed, and a local variable can only be passed to a pointer parameter of a macro or a procedure. loc: %", storageClass, GetLocationString(node));

         // *v.xy in buffer memory is a real pointer. anywhere else it can only be the argument of a pointer parameter, which loads and stores through the VectorPart
         if (storageClass == .PhysicalStorageBuffer && IsVectorPart(subexpressionLValueSSAId)) {
            subexpressionLValueSSAId = GetPointerToVectorPart(data, function, GetVectorPart(data, subexpressionLValueSSAId), subexpressionLValueSpirvType);
         }

         RETURN(subexpressionLValueSSAId, subexpressionLValueSpirvType);
      }

      case #char "-"; {
         subexpressionSSAId := GenerateInstructions(data, cuo.subexpression, general, function, currentFunction);

         info, isNumeric := GetNumericInfo(subexpressionType);

         op: SpvOp;
         #if false {
         } else if (isNumeric && info.kind == .Float) {
            op = .FNegate;
         } else if (isNumeric && info.kind == .Signed) {
            op = .SNegate;
         } else {
            assert(false, "operator % of % is not supported. (an operator procedure cant be used either, the jai compiler doesnt tell the metaprogram which one is called. call a procedure instead). loc: %", OperatorToString(cuo.operator_type), TypeName(subexpressionType), GetLocationString(node));
         }

         WriteSingleInstructionIfReachable(
            function,
            *data.isBlockReachable,
            op,
            GetSSAId(data, .{ type = ._Type, _type = subexpressionType }),
            resultSSAId,
            subexpressionSSAId
         );

         RETURN(resultSSAId, subexpressionType);
      }

      // .A, a value of an enum whose type is inferred. the subexpression is the constant.
      case #char "."; {
         valueSpirvType: *Type_Info;
         valueSSAId := GenerateInstructions(data, cuo.subexpression, general, function, currentFunction, .{ spirvShouldHaveBeenType = subexpressionType }, spirvType = *valueSpirvType, identifierOut = identifierOut);
         RETURN(valueSSAId, valueSpirvType);
      }

      case #char "!"; #through;
      case #char "~"; {
         // jai casts the x of !x to bool, but not if it is a constant (!5)
         if (cuo.operator_type == #char "!") {
            value, isConstant := EvaluateConstant(data, cuo.subexpression);
            if (isConstant && (value.kind == .Int || value.kind == .Float)) subexpressionType = cast(*Type_Info) bool;
         }

         subexpressionSSAId := GenerateInstructions(data, cuo.subexpression, general, function, currentFunction, .{ spirvShouldHaveBeenType = subexpressionType });

         info, isNumeric := GetNumericInfo(subexpressionType);

         op: SpvOp;
         #if false {
         } else if (cuo.operator_type == #char "!" && isNumeric && info.kind == .Bool) {
            op = .LogicalNot;
         } else if (cuo.operator_type == #char "~" && isNumeric && (info.kind == .Signed || info.kind == .Unsigned)) {
            op = .Not;
         } else {
            AssertNotDistinctType(subexpressionType, node);
            assert(false, "operator % of % is not supported. (an operator procedure cant be used either, the jai compiler doesnt tell the metaprogram which one is called. call a procedure instead). loc: %", OperatorToString(cuo.operator_type), TypeName(subexpressionType), GetLocationString(node));
         }

         WriteSingleInstructionIfReachable(
            function,
            *data.isBlockReachable,
            op,
            GetSSAId(data, .{ type = ._Type, _type = subexpressionType }),
            resultSSAId,
            subexpressionSSAId
         );

         RETURN(resultSSAId, subexpressionType);
      }

      case; assert(false, "not yet implemented! type: %", cuo.operator_type);
   }

   assert(false, "didnt return!, node.kind: %, loc: %", node.kind, node.location);
   return 696969;
}

GenerateBinaryOperator :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cbo := cast(*Code_Binary_Operator) node;

   if cbo.operator_type == {
      case #char "<";            #through;
      case #char ">";            #through;
      case .LESS_OR_EQUAL;       #through;
      case .GREATER_OR_EQUAL;    #through;
      case .IS_EQUAL;            #through;
      case .IS_NOT_EQUAL; {
         rightType := GetNodeType(cbo.right);
         leftType := GetNodeType(cbo.left);

         // pointers are compared by their addresses
         if (leftType.type == TYPE_INFO_POINTER_TAG && rightType.type == TYPE_INFO_POINTER_TAG) {
            assert(cbo.operator_type == .IS_EQUAL || cbo.operator_type == .IS_NOT_EQUAL, "pointers can only be compared with == and !=. loc: %", GetLocationString(node));

            u64TypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) u64 });
            addresses: [2] SSAId;
            for operand, operandIndex: (*Code_Node).[cbo.left, cbo.right] {
               pointerSSAId := GenerateInstructions(data, operand, general, function, currentFunction, .{ spirvShouldHaveBeenType = ifx operandIndex == 0 then leftType else rightType });
               addresses[operandIndex] = GetNextSSAId(data);
               WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ConvertPtrToU, u64TypeSSAId, addresses[operandIndex], pointerSSAId);
            }

            boolType := cast(*Type_Info) bool;
            resultSSAId := GetNextSSAId(data);
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, ifx cbo.operator_type == .IS_EQUAL then SpvOp.IEqual else .INotEqual, GetSSAId(data, .{ type = ._Type, _type = boolType }), resultSSAId, addresses[0], addresses[1]);
            RETURN(resultSSAId, boolType);
         }

         assert(CompareType(leftType, rightType), "not yet implemented! comparing different types. left: %, right: %, loc: %", leftType.*, rightType.*, GetLocationString(node));
         type := leftType;

         resultSSAId := GetNextSSAId(data);

         leftSSAId := GenerateInstructions(data, cbo.left, general, function, currentFunction, .{ spirvShouldHaveBeenType = leftType });
         rightSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = rightType });

         info, isNumeric := GetNumericInfo(type);
         AssertNotUserOperator(leftType, rightType, cbo);
         assert(isNumeric, "not yet implemented! comparing type: %, loc: %", type.*, GetLocationString(node));

         op := GetComparisonOp(cbo.operator_type, info.kind);
         resultType := GetNumericType(.Bool, 0, info.components);

         WriteSingleInstructionIfReachable(
            function,
            *data.isBlockReachable,
            op,
            GetSSAId(data, .{ type = ._Type, _type = resultType }),
            resultSSAId,
            leftSSAId,
            rightSSAId
         );

         RETURN(resultSSAId, resultType);
      }

      // jai short circuits && and ||, the right operand is evaluated only if needed. so these cant be a single OpLogicalAnd/OpLogicalOr.
      //    result := left;
      //    if  result  result = right;    // &&
      //    if !result  result = right;    // ||
      case .LOGICAL_AND; #through;
      case .LOGICAL_OR; {
         boolType := cast(*Type_Info) bool;
         boolTypeIdentifier: Identifier = .{ type = ._Type, _type = boolType };

         storageClass := SpvStorageClass.Function;
         resultVariableSSAId := GetNextSSAId(data);
         WriteSingleInstruction(
            general,
            .Variable,
            GetSSAId(data, .{ type = ._Type, _type = GetPointerType(boolType, storageClass) }),
            resultVariableSSAId,
            storageClass
         );

         leftSSAId := GenerateInstructions(data, cbo.left, general, function, currentFunction, .{ spirvShouldHaveBeenType = boolType });
         Store(data, function, resultVariableSSAId, leftSSAId, SpvStorageClass.Function, boolType);

         rightLabelSSAId := GetNextSSAId(data);
         mergeLabelSSAId := GetNextSSAId(data);

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SelectionMerge, mergeLabelSSAId, SpvSelectionControlMask.MaskNone);
         if (cbo.operator_type == .LOGICAL_AND) {
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, leftSSAId, rightLabelSSAId, mergeLabelSSAId);
         } else {
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, leftSSAId, mergeLabelSSAId, rightLabelSSAId);
         }

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, rightLabelSSAId);
         rightSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = boolType });
         Store(data, function, resultVariableSSAId, rightSSAId, SpvStorageClass.Function, boolType);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, mergeLabelSSAId);

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
         resultSSAId := Load(data, function, boolTypeIdentifier, resultVariableSSAId, SpvStorageClass.Function);

         RETURN(resultSSAId, boolType);
      }

      case .ARRAY_SUBSCRIPT;
         DESCRIPTOR_HEAP_BODY :: (elementType: *Type_Info, heapIdentifier: Identifier, caller := #scope_caller) #expand {
            data, cbo, additionalData := caller.data, caller.cbo, caller.additionalData;
            assert(additionalData.isLValue == false, "i am kinda treating this as a intrinsic function call. maybe i should just have idk a function instead of an intrinsic array. idk.");

            indexSSAId := GenerateInstructions(data, cbo.right, caller.general, caller.function, caller.currentFunction, .{ spirvShouldHaveBeenType = type_info(s32) });
            tira := New(TypeInfoRuntimeArray);
            tira.elementType = GetDescriptorHeapArrayElementType(elementType);
            baseTypeIdentifier: Identifier = .{ type = ._Type, _type = tira };

            storageClass := SpvStorageClass.UniformConstant;
            returnTypeIdentifier := GetPointerTypeIdentifier(type_info(void), storageClass);

            lValueSSAId := GetNextSSAId(data);

            WriteSingleInstructionIfReachable(
               caller.function,
               *data.isBlockReachable,
               .UntypedAccessChainKHR,
               GetSSAId(data, returnTypeIdentifier),
               lValueSSAId,
               GetSSAId(data, baseTypeIdentifier),
               GetSSAId(data, heapIdentifier),
               indexSSAId
            );

            dereferencedSSAId := Load(data, caller.function, .{ type = ._Type, _type = elementType }, lValueSSAId, SpvStorageClass.Function);
            RETURN(dereferencedSSAId, elementType);
         }

         // checking if the variable is an intrinsic array. spirvIntrinsics.images[i] is images[i]
         subscriptBase := SkipScopeAccess(cbo.left);
         if (subscriptBase.kind == .IDENT) {
            ci := cast(*Code_Ident) subscriptBase;
            variable := GetVariableIdentifier(data, ci);
            if false {
            } else if (IdentifierCompare(variable, meshVerticesVariableIdentifier) || IdentifierCompare(variable, meshPrimitivesVariableIdentifier)) {
               // do nothing. DoDotsAndArraySubscripts works for this.
            } else if (GetMeshPrimitiveIndicesIndex(variable) != -1) {
               // do nothing. DoDotsAndArraySubscripts works for this.
            } else if (IdentifierCompare(variable, imageHeapVariableIdentifier)) {
               assert(additionalData.accessChainBaseArrayElementTypeIfImageHeap != null, "% can only be used as the image argument of a texture or image function (the type of the image is decided by how it is used, so it cant be stored in a variable). loc: %", IMAGE_HEAP_VARIABLE_NAME, GetLocationString(node));
               DESCRIPTOR_HEAP_BODY(additionalData.accessChainBaseArrayElementTypeIfImageHeap, variable);
            } else if (IdentifierCompare(variable, samplerHeapVariableIdentifier)) {
               DESCRIPTOR_HEAP_BODY(type_info(__Sampler__), variable);
            }
         }

         #through;
      case #char ".";
         // E.A (a value of an enum) or Module.CONSTANT. the right side is the constant.
         if (cbo.operator_type == #char "." && cbo.left.type != null && cbo.left.type.type == .TYPE && cbo.right.kind == .IDENT) {
            rightDeclaration := (cast(*Code_Ident) cbo.right).resolved_declaration;
            if (rightDeclaration != null && (rightDeclaration.flags & .IS_CONSTANT)) {
               valueSpirvType: *Type_Info;
               valueSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetNodeType(cbo.right) }, spirvType = *valueSpirvType, identifierOut = identifierOut);
               RETURN(valueSSAId, valueSpirvType);
            }
         }

         chainSpirvType: *Type_Info;
         chainSSAId := DoDotsAndArraySubscripts(data, function, cbo, currentFunction, additionalData.isLValue, lValueOut, *chainSpirvType, lValueOutSpirvType);
         RETURN(chainSSAId, chainSpirvType);

      case #char "%";         #through;
      case #char "&";         #through;
      case #char "|";         #through;
      case #char "^";         #through;
      case .SHIFT_LEFT;       #through;
      case .SHIFT_RIGHT;      #through;
      case .ROTATE_LEFT;      #through;
      case .ROTATE_RIGHT;     #through;
      case #char "/";         #through;
      case #char "*";         #through;
      case #char "-";         #through;
      case #char "+"; {
         leftType := GetNodeType(cbo.left);
         rightType := GetNodeType(cbo.right);

         //
         // in some cases the jai compiler converts the type, sometimes it doesnt.
         // in the following it does report the type of literal as float:
         //    f: f32x4;
         //    f.x = f.y + 4;
         //
         // but in the following it reports as s64:
         //    f: f32x4;
         //    f = .{ -1, -1, 0.5, 1 }
         //
         // so below i say the type of the node itself but i dont think thats always going to turn out to be true.
         // the good thing is that the validator can spot this mistake, so as long as i validate the output im fine.
         // if something doesnt work then i will inspect and fix it, not now.
         //
         //       - apila, 07/05/26
         //

         // pointer arithmetic: p + n, n + p, p - n (see OffsetPointer) and p - q (see PointerDifference). the operands are generated in order, the integer as u64.
         leftIsPointer := leftType.type == TYPE_INFO_POINTER_TAG;
         rightIsPointer := rightType.type == TYPE_INFO_POINTER_TAG;
         if ((cbo.operator_type == #char "+" || cbo.operator_type == #char "-") && (leftIsPointer || rightIsPointer)) {
            u64Type := cast(*Type_Info) u64;
            leftSpirvType: *Type_Info;
            rightSpirvType: *Type_Info;
            leftSSAId := GenerateInstructions(data, cbo.left, general, function, currentFunction, .{ spirvShouldHaveBeenType = ifx leftIsPointer then null else u64Type }, spirvType = *leftSpirvType);
            rightSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = ifx rightIsPointer then null else u64Type }, spirvType = *rightSpirvType);
            assert(leftSpirvType != null && rightSpirvType != null, "loc: %", GetLocationString(node));

            if (leftIsPointer && rightIsPointer) {
               assert(cbo.operator_type == #char "-", "loc: %", GetLocationString(node));
               resultSSAId := PointerDifference(data, function, leftSSAId, cast(*TypeInfoPointer) leftSpirvType, rightSSAId, cast(*TypeInfoPointer) rightSpirvType, node);
               RETURN(resultSSAId, cast(*Type_Info) s64);
            }

            if (leftIsPointer) {
               resultSSAId := OffsetPointer(data, function, leftSSAId, cast(*TypeInfoPointer) leftSpirvType, rightSSAId, cbo.operator_type == #char "-", node);
               RETURN(resultSSAId, leftSpirvType);
            }

            assert(cbo.operator_type == #char "+", "loc: %", GetLocationString(node)); // n - p is not allowed by jai
            resultSSAId := OffsetPointer(data, function, rightSSAId, cast(*TypeInfoPointer) rightSpirvType, leftSSAId, false, node);
            RETURN(resultSSAId, rightSpirvType);
         }

         // not sure about literalShouldHaveBeenTypes here
         AssertNotUserOperator(leftType, rightType, cbo);
         leftType, rightType = GetArithmeticOperandTypes(leftType, rightType, cbo.operator_type);
         leftId := GenerateInstructions(data, cbo.left, general, function, currentFunction, .{ spirvShouldHaveBeenType = leftType });
         rightId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = rightType });

         binaryArithmeticSpirvType: *Type_Info;
         binaryArithmeticSSAId := DoBinaryArithmetic(data, function, leftType, leftId, rightType, rightId, cbo.operator_type, cbo, spirvType = *binaryArithmeticSpirvType);
         assert(binaryArithmeticSpirvType != null);

         RETURN(binaryArithmeticSSAId, binaryArithmeticSpirvType);
      }

      // c += x;
      // c = c + x;
      case .PLUS_ASSIGN;         #through;
      case .MINUS_ASSIGN;        #through;
      case .TIMES_ASSIGN;        #through;
      case .DIV_ASSIGN;          #through;
      case .MOD_ASSIGN;          #through;
      case .BITWISE_AND_ASSIGN;  #through;
      case .BITWISE_OR_ASSIGN;   #through;
      case .BITWISE_XOR_ASSIGN;  #through;
      case .SHIFT_LEFT_ASSIGN;   #through;
      case .SHIFT_RIGHT_ASSIGN;  #through;
      case .ROTATE_LEFT_ASSIGN;  #through;
      case .ROTATE_RIGHT_ASSIGN; {
         assert(cbo.left.kind == .IDENT ||
               (cbo.left.kind == .BINARY_OPERATOR && cbo.left.(*Code_Binary_Operator).operator_type == #char ".") ||
               (cbo.left.kind == .BINARY_OPERATOR && cbo.left.(*Code_Binary_Operator).operator_type == .ARRAY_SUBSCRIPT) ||
               (cbo.left.kind == .UNARY_OPERATOR  && cbo.left.(*Code_Unary_Operator).operator_type == .POSTFIX_DEREFERENCE) ||
               (cbo.left.kind == .UNARY_OPERATOR  && cbo.left.(*Code_Unary_Operator).operator_type == .POINTER_DEREFERENCE),
               "cbo.left.kind: %", cbo.left.kind
         );

         leftType := GetNodeType(cbo.left);
         rightType := GetNodeType(cbo.right);

         // like jai, the left side (its address and its value) is evaluated before the right side: in a[F()] += G(); F is called first, and G doesnt change the value that is added to

         target := GenerateCompoundAssignmentTarget(data, cbo.left, general, function, currentFunction);
         valueType := GetCompoundAssignmentValueType(leftType, rightType, cbo.operator_type, node);
         valueSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
         resultSSAId := StoreCompoundAssignment(data, function, target, valueSSAId, valueType, cbo);
         RETURN(resultSSAId, null);
      }

      // jai short circuits these like && and ||: in a[F()] &&= G(); F is called first, and G is called only if a[F()] is true.
      //    if  target  target = right;    // &&=
      //    if !target  target = right;    // ||=
      // the ones with more than one target dont short circuit, see StoreCompoundAssignment.
      case .LOGICAL_AND_ASSIGN; #through;
      case .LOGICAL_OR_ASSIGN; {
         boolType := cast(*Type_Info) bool;
         target := GenerateCompoundAssignmentTarget(data, cbo.left, general, function, currentFunction);

         rightLabelSSAId := GetNextSSAId(data);
         mergeLabelSSAId := GetNextSSAId(data);

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SelectionMerge, mergeLabelSSAId, SpvSelectionControlMask.MaskNone);
         if (cbo.operator_type == .LOGICAL_AND_ASSIGN) {
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, target.valueSSAId, rightLabelSSAId, mergeLabelSSAId);
         } else {
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, target.valueSSAId, mergeLabelSSAId, rightLabelSSAId);
         }

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, rightLabelSSAId);
         rightSSAId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = boolType });
         Store(data, function, target.addressSSAId, rightSSAId, target.addressType.storageClass, boolType);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, mergeLabelSSAId);

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
         return 0;
      }

      // there is a problem with this. i assume that this is assignment operator. but it is not always one. i mean a little different sometimes.
      // for example consider this:
      //       payload: RgenPayload = .{ visible = true };
      // the right handside should generate a constant struct. it shouldnt emit a OpStore instruction. even if it were to emit OpStore instruction the lvalue calculations below needs to change.
      //             - apila, 09/09/26
      case #char "="; {
         // either a variable or access chain or pointer deference
         assert(cbo.left.kind == .IDENT ||
               (cbo.left.kind == .BINARY_OPERATOR && cbo.left.(*Code_Binary_Operator).operator_type == #char ".") ||
               (cbo.left.kind == .BINARY_OPERATOR && cbo.left.(*Code_Binary_Operator).operator_type == .ARRAY_SUBSCRIPT) ||
               (cbo.left.kind == .UNARY_OPERATOR  && cbo.left.(*Code_Unary_Operator).operator_type == .POSTFIX_DEREFERENCE) ||
               (cbo.left.kind == .UNARY_OPERATOR  && cbo.left.(*Code_Unary_Operator).operator_type == .POINTER_DEREFERENCE),
               "cbo.left.kind: %", cbo.left.kind
         );

         leftType := GetNodeType(cbo.left);

         // like jai, the address is evaluated before the value: in a[F()] = G(); F is called first
         leftIdSpirvType: *Type_Info;
         leftId := GenerateInstructions(data, cbo.left, general, function, currentFunction, .{ isLValue = true }, spirvType = *leftIdSpirvType);

         rightId := GenerateInstructions(data, cbo.right, general, function, currentFunction, .{ spirvShouldHaveBeenType = leftType });

         assert(leftIdSpirvType != null, "loc: %:%", node.l0, node.c0);
         assert(leftIdSpirvType.type == TYPE_INFO_POINTER_TAG);

         tipLeftId := cast(*TypeInfoPointer) leftIdSpirvType;
         AssertWritable(data, tipLeftId, node);

         Store(
            data,
            function,
            leftId,
            rightId,
            tipLeftId.storageClass,
            tipLeftId.pointerTo
         );

         RETURN(rightId, null);
      }

   }

   assert(false, "didnt return!, node.kind: %, loc: %", node.kind, node.location);
   return 696969;
}

GenerateProcedureCall :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cpc := cast(*Code_Procedure_Call) node;
   procedureExpression := SkipScopeAccess(cpc.procedure_expression); // spirvIntrinsics.f() is f()
   assert(procedureExpression.kind == .IDENT ||
          procedureExpression.kind == .BINARY_OPERATOR,
          "kind: %", procedureExpression.kind
   );

   header := GetHeaderFromCodeProcedureCall(cpc);

   if (IsMacroProcedure(header)) {
      expansion := cpc.macro_expansion_block;
      assert(expansion != null, "macro call has no expansion: %", header.name);
      array_add(*data.macroExpansionCalls, cpc);
      defer data.macroExpansionCalls.count -= 1;

      // a return in the expansion returns from this macro (code inserted into it can return from somewhere else, see GetInsertReturnDepth)
      array_add(*data.returnDepths, data.macroExpansionCalls.count);
      defer data.returnDepths.count -= 1;

      // a macro that returns a scope (return,macro_constant scope;) doesnt return a value, the scope is only known at compile time (see the .USING case)
      returnTypeIdentifier := GetReturnTypeIdentifier(xx header.type);
      returnsValue := returnTypeIdentifier.type != .Void && returnTypeIdentifier._type.type != .SCOPE;
      returnType := ifx returnsValue then returnTypeIdentifier._type else null;

      // the expansion is a scope. its defers run when it ends, the `defers when the scope the macro is called from ends.
      array_add(*data.macroDeferBases, data.deferStack.count);
      defer {
         data.deferStack.count = data.macroDeferBases[data.macroDeferBases.count - 1];
         data.macroDeferBases.count -= 1;
      }

      if (!MacroHasEarlyReturn(expansion)) {
         // the only return (if any) is the last statement, so the expansion is just inlined.
         for expansion.statements {
            if (GenerateMacroStatement(data, it, general, function, currentFunction)) continue;

            mr := cast(*Code_Return) it;
            if (!returnsValue) break;

            // the value is evaluated before the defers run
            assert(mr.arguments_unsorted.count == 1, "macro return count: %", mr.arguments_unsorted.count);
            returnSSAId := GenerateInstructions(data, mr.arguments_unsorted[0].expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = returnType });
            GenerateDefers(data, data.macroDeferBases[data.macroDeferBases.count - 1], general, function, currentFunction);
            RETURN(returnSSAId, returnType);
         }

         assert(!returnsValue, "macro % must return a value. loc: %", header.name, GetLocationString(node));
         GenerateDefers(data, data.macroDeferBases[data.macroDeferBases.count - 1], general, function, currentFunction);
         RETURN(0, null);
      }

      //
      // the macro returns from inside of something (for example an if). spirv only allows branching out of a construct
      // with break, so the expansion is put in a loop that runs once and return is a break out of it:
      //    result: T;
      //    do {
      //       ...
      //       result = x; break;    // return x;
      //       ...
      //    } while false;
      //    result
      //
      resultVariableType := ifx returnsValue then GetFunctionStorageClassType(returnType) else null;
      resultVariableSSAId: SSAId;
      if (returnsValue) {
         storageClass := SpvStorageClass.Function;
         resultVariableSSAId = GetNextSSAId(data);
         WriteSingleInstruction(
            general,
            .Variable,
            GetSSAId(data, .{ type = ._Type, _type = GetPointerType(resultVariableType, storageClass) }),
            resultVariableSSAId,
            storageClass
         );
         NoteBufferPointerDeclaration(data, resultVariableSSAId, GetPointerType(resultVariableType, storageClass));
      }

      headerLabelSSAId := GetNextSSAId(data);
      bodyLabelSSAId := GetNextSSAId(data);
      continueLabelSSAId := GetNextSSAId(data);
      mergeLabelSSAId := GetNextSSAId(data);

      // break and continue inside the macro body (outside of its own loops) are not for this loop, they skip it. return is the only way to branch to its merge block.
      loopData: LoopData = .{ mergeLabelSSAId = mergeLabelSSAId, continueLabelSSAId = continueLabelSSAId, deferBase = data.deferStack.count, isMacro = true };
      array_add(*data.loopStack, *loopData);

      array_add(*data.macroReturns, .{ depth = data.macroExpansionCalls.count, resultVariableSSAId = resultVariableSSAId, resultType = resultVariableType, loopIndex = data.loopStack.count - 1 });
      defer data.macroReturns.count -= 1;

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, headerLabelSSAId);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, headerLabelSSAId);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .LoopMerge, mergeLabelSSAId, continueLabelSSAId, SpvLoopControlMask.MaskNone);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, bodyLabelSSAId);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, bodyLabelSSAId);

      canHaveReturned := false;
      for expansion.statements {
         if (!data.isBlockReachable) break; // see GenerateBlock

         // defer,scope(caller) only runs if it is reached. it is generated at the end of the scope of the caller, where it isnt known anymore if the macro returned before it
         isScopedDefer := it.kind == .DEFER && (cast(*Code_Defer) it).scope_argument != null;
         assert(!(canHaveReturned && isScopedDefer), "defer,scope(s) after a return of the macro is not supported, it would run even if the macro returned before it. move it before the first return. loc: %", GetLocationString(it));

         isReturn := !GenerateMacroStatement(data, it, general, function, currentFunction);
         if (isReturn) GenerateInstructions(data, it, general, function, currentFunction); // see the .RETURN case
         if (ContainsReturn(it)) canHaveReturned = true;
      }

      GenerateDefers(data, data.macroDeferBases[data.macroDeferBases.count - 1], general, function, currentFunction);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, continueLabelSSAId);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, continueLabelSSAId);
      falseSSAId := GetSSAId(data, .{ type = .BoolLiteral, boolLiteral = false });
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, falseSSAId, headerLabelSSAId, mergeLabelSSAId);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
      EndLoop(data, function);

      if (!returnsValue) RETURN(0, null);

      resultSSAId := Load(data, function, .{ type = ._Type, _type = resultVariableType }, resultVariableSSAId, SpvStorageClass.Function);
      RETURN(resultSSAId, resultVariableType);
   }

   identifierExpression: *Code_Ident;
   if (procedureExpression.kind == .IDENT) {
      identifierExpression = cast(*Code_Ident) procedureExpression;
   } else if (procedureExpression.kind == .BINARY_OPERATOR) {
      // named module.
      // or possibly it could be a function pointer inside a struct but in spirv function pointers is not allowed.
      // maybe for that reason i should check if the left hand side is a struct.

      cbo := cast(*Code_Binary_Operator) procedureExpression;

      // named module
      if (cbo.left.type.type == .TYPE) {
         assert(cbo.right.kind == .IDENT, "kind: %", cbo.right.kind);

         identifierExpression = xx cbo.right;
      } else {
         assert(false, "type: %", cbo.left.type.type);
      }
   }

   identifierName := identifierExpression.name;
   arguments := cpc.arguments_sorted; // in the order of the parameters, the compiler puts named arguments in their place

   //
   // for intrinsic functions i need to get the argument type from the function header, and DetermineCodeNodeTypes only operates on Code_Nodes that are child of the entry point function.
   // the .DECLARATION case of DetermineCodeNodeTypes assumes this (for decorationless copy), so i cant use the same code for operating on Code_Nodes that are outside of the entry point function.
   // this means i cant have weird parameter types to intrinsic functions, which i think is true for all intrinsic functions but i cant gurantee shit. how the type thingy works is very shady but idk.
   // i need more information from compiler to idk. anyways thats why i use the Code_Node type directly of an argument of an intrinsic function, surely will never go wrong Clueless.
   //
   //                            - apila, 08/06/26
   //
   // the above thing about DetermineCodeNodeTypes no longer true. it can be used in any Code_Node (you need to get the context from the metaprogram beforehand tho).
   // so i prolly need to update the code below. surely i will do it in a timely manner Clueless.oO(shirley)
   //
   //                            - apila, 10/06/26
   //
   // sin, cos, clamp, dot, mul... (see MATH_INTRINSICS)
   if (IsIntrinsicProcedure(header)) {
      mathIntrinsic := GetMathIntrinsic(header.name);
      if (mathIntrinsic != null) {
         resultSpirvType: *Type_Info;
         resultSSAId := GenerateMathIntrinsic(data, mathIntrinsic, cpc, header, general, function, currentFunction, *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }

      // RayQueryInitialize, RayQueryProceed, RayQueryGetIntersectionT... (see RAY_QUERY_INTRINSICS)
      rayQueryIntrinsic := GetRayQueryIntrinsic(identifierName);
      if (rayQueryIntrinsic != null) {
         resultSpirvType: *Type_Info;
         resultSSAId := GenerateRayQueryIntrinsic(data, rayQueryIntrinsic.op, rayQueryIntrinsic.intersection, cpc, header, general, function, currentFunction, *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }

      // HitObjectTraceRay, HitObjectIsHit, HitObjectExecuteShader, ReorderThread... (see HIT_OBJECT_INTRINSICS)
      hitObjectIntrinsic := GetHitObjectIntrinsic(identifierName, header.arguments.count);
      if (hitObjectIntrinsic != null) {
         resultSpirvType: *Type_Info;
         resultSSAId := GenerateHitObjectIntrinsic(data, hitObjectIntrinsic.op, cpc, header, general, function, currentFunction, *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }

      // texture, texelfetch3d, ImageRead... (see RESOURCE_FUNCTIONS. ImageWrite is below)
      resourceFunction := GetResourceFunction(identifierName);
      if (resourceFunction != null && resourceFunction.operation != .Write) {
         resultSpirvType: *Type_Info;
         resultSSAId := GenerateTextureFunction(data, resourceFunction, cpc, header, general, function, currentFunction, *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }

      // SubgroupAdd, SubgroupBallot... (see SUBGROUP_INTRINSICS)
      subgroupIntrinsic := GetSubgroupIntrinsic(identifierName);
      if (subgroupIntrinsic != null) {
         resultSpirvType: *Type_Info;
         resultSSAId := GenerateSubgroupIntrinsic(data, subgroupIntrinsic, cpc, header, general, function, currentFunction, *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }
   }

   if identifierName == {
      // vectorcast(T, v): each component converted (the conversion of cast for scalars). T is the return type
      case VECTOR_CAST_NAME; {
         // T is baked into the instance, v is the only argument
         assert(arguments.count == 1, "loc: %", GetLocationString(node));
         valueSpirvType: *Type_Info;
         valueSSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, spirvType = *valueSpirvType);
         assert(valueSpirvType != null, "loc: %", GetLocationString(node));

         castTo := (cast(*Type_Info_Procedure) header.type).return_types[0];
         toInfo, toIsNumeric := GetNumericInfo(castTo);
         fromInfo, fromIsNumeric := GetNumericInfo(valueSpirvType);
         assert(toIsNumeric && fromIsNumeric && toInfo.components > 1 && toInfo.components == fromInfo.components && toInfo.kind != .Bool && fromInfo.kind != .Bool, "% converts a vector of integers or floats to one with the same number of components. from: %, to: %, loc: %", VECTOR_CAST_NAME, TypeName(valueSpirvType), TypeName(castTo), GetLocationString(node));

         resultSpirvType: *Type_Info;
         resultSSAId := DoCast(data, function, castTo, valueSpirvType, valueSSAId, node, spirvType = *resultSpirvType);
         RETURN(resultSSAId, resultSpirvType);
      }

      // swizzle(v, "zyx") is OpVectorShuffle, swizzle(*v, "xz", value) stores the components one by one. "zyx" is baked into the instance
      case SWIZZLE_NAME; {
         components := GetSwizzleComponents(header, node);

         if (header.arguments.count == 1) {
            vectorSSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[0].type });
            resultType := (cast(*Type_Info_Procedure) header.type).return_types[0];
            resultSSAId := EmitVectorShuffle(data, function, resultType, vectorSSAId, components);
            RETURN(resultSSAId, resultType);
         }

         // the address is only stored to, so it can be in any memory that can be written (also a mesh output, whose address cant be taken)
         target := SkipScopeAccess(arguments[0]);
         addressSpirvType: *Type_Info;
         addressSSAId: SSAId;
         if (target.kind == .UNARY_OPERATOR && (cast(*Code_Unary_Operator) target).operator_type == #char "*") {
            addressSSAId = GenerateInstructions(data, (cast(*Code_Unary_Operator) target).subexpression, general, function, currentFunction, .{ isLValue = true }, spirvType = *addressSpirvType);
         } else {
            addressSSAId = GenerateInstructions(data, target, general, function, currentFunction, .{ isPointerArgument = true }, spirvType = *addressSpirvType);
         }
         assert(addressSpirvType != null && addressSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(node));
         addressType := cast(*TypeInfoPointer) addressSpirvType;
         AssertWritable(data, addressType, node);

         valueSSAId := GenerateInstructions(data, arguments[1], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[1].type });

         part: VectorPart = .{ vectorSSAId = addressSSAId, storageClass = addressType.storageClass, vectorType = addressType.pointerTo, components = components };
         if (IsVectorPart(addressSSAId)) part = GetPartOfVectorPart(GetVectorPart(data, addressSSAId), components); // swizzle(*v.xyz, "zx", value)
         StoreVectorPart(data, function, part, valueSSAId);
         RETURN(0, null);
      }

      case SET_MESH_OUTPUTS_NAME; {
         vertexCountExpression := arguments[0];
         primitiveCountExpression := arguments[1];

         // literalShouldHaveBeenType is needed here. meanign that i cant use node.type as literalShouldHaveBeenType. because jai reports literals as s64.
         // it doesnt do the conversion here. in direct assign it does tho.
         //    - apila, 07/05/26
         vertexCountSSAId := GenerateInstructions(data, vertexCountExpression, general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[0].type });
         primitiveCountSSAId := GenerateInstructions(data, primitiveCountExpression, general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[1].type });

         WriteSingleInstructionIfReachable(
            function,
            *data.isBlockReachable,
            .SetMeshOutputsEXT,
            vertexCountSSAId,
            primitiveCountSSAId
         );

         return 42000; // doesnt matter since OpSetMeshOutputsEXT doesnt return
      }

      case EMIT_MESH_TASKS_NAME; {
         assert(data.shaderType == .Task, "% only exists in task shaders. loc: %", identifierName, GetLocationString(node));
         NoteInvocationEnd(data, identifierName, node, currentFunction);

         operands: [..] Any;
         for 0..2 {
            groupCountSSAId := GenerateInstructions(data, arguments[it], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[it].type });
            array_add(*operands, ac(groupCountSSAId));
         }

         if (arguments.count == 4) {
            payloadSpirvType: *Type_Info;
            payloadSSAId := GenerateInstructions(data, arguments[3], general, function, currentFunction, spirvType = *payloadSpirvType);
            assert(payloadSpirvType != null && payloadSpirvType.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) payloadSpirvType).storageClass == .TaskPayloadWorkgroupEXT, "the payload of % is the address of a @% variable. loc: %", identifierName, TASK_PAYLOAD_QUALIFIER, GetLocationString(node));
            assert(payloadSSAId == GetSSAId(data, data.taskPayloadVariableIdentifier), "the payload of % is the address of the @% variable itself, not of something in it. loc: %", identifierName, TASK_PAYLOAD_QUALIFIER, GetLocationString(node));
            array_add(*operands, ac(payloadSSAId));
         }

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .EmitMeshTasksEXT, .. operands);
         RETURN(0, null);
      }

      case IMAGE_WRITE_FUNCTION_NAME; {
         imageNode := arguments[0];

         coordinateNode := arguments[1];
         coordinateType := GetNodeType(header.arguments[1]);

         texelNode := arguments[2];
         texelType := GetNodeType(header.arguments[2]);

         sampledType := GetScalarTypeOrVectorElementType(texelType);

         imageType := New(TypeInfoImage);
         imageType.* = .{
            sampledType       = sampledType,
            dimensionality    = ._2D,
            depth             = 0, // maybe use 2 idk. in texture functions i have seperate overloads for depth i think, but for this idk.    - apila, 11/09/26
            arrayed           = 0,
            ms                = 0,
            sampled           = 2,
            imageFormat       = .Unknown,
         };

         imageSSAId        := GenerateInstructions(data, imageNode,      general, function, currentFunction, .{ accessChainBaseArrayElementTypeIfImageHeap = imageType });
         coordinateSSAId   := GenerateInstructions(data, coordinateNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = coordinateType });
         texelSSAId        := GenerateInstructions(data, texelNode,      general, function, currentFunction, .{ spirvShouldHaveBeenType = texelType });

         WriteSingleInstructionIfReachable(
            function,
            *data.isBlockReachable,
            .ImageWrite,
            imageSSAId,
            coordinateSSAId,
            texelSSAId
         );

         RETURN(0, null);
      }

      case DISCARD_FUNCTION_NAME; {
         assert(data.shaderType == .Fragment, "% only exists in fragment shaders. loc: %", identifierName, GetLocationString(node));
         data.usesDemote = true;
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .DemoteToHelperInvocation);
         RETURN(0, null);
      }

      // OpControlBarrier Workgroup Workgroup AcquireRelease|WorkgroupMemory, like barrier() in glsl
      case DEBUG_PRINT_FUNCTION_NAME; {
         GenerateDebugPrint(data, cpc, general, function, currentFunction);
         RETURN(0, null);
      }

      case IGNORE_INTERSECTION_FUNCTION_NAME; #through;
      case TERMINATE_RAY_FUNCTION_NAME; {
         assert(data.shaderType == .Rahit, "% only exists in rahit shaders. loc: %", identifierName, GetLocationString(node));
         NoteInvocationEnd(data, identifierName, node, currentFunction);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, ifx identifierName == IGNORE_INTERSECTION_FUNCTION_NAME then SpvOp.IgnoreIntersectionKHR else .TerminateRayKHR);
         RETURN(0, null);
      }

      case REPORT_INTERSECTION_FUNCTION_NAME; {
         assert(data.shaderType == .Rint, "% only exists in rint shaders. loc: %", identifierName, GetLocationString(node));
         hitTSSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[0].type });
         hitKindSSAId := GenerateInstructions(data, arguments[1], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[1].type });

         boolType := cast(*Type_Info) bool;
         resultSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ReportIntersectionKHR, GetSSAId(data, .{ type = ._Type, _type = boolType }), resultSSAId, hitTSSAId, hitKindSSAId);
         RETURN(resultSSAId, boolType);
      }

      case EXECUTE_CALLABLE_FUNCTION_NAME; {
         assert(data.shaderType == .Rgen || data.shaderType == .Rchit || data.shaderType == .Rmiss || data.shaderType == .Rcall, "% only exists in rgen, rchit, rmiss and rcall shaders. loc: %", identifierName, GetLocationString(node));
         sbtIndexSSAId := GenerateInstructions(data, arguments[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = header.arguments[0].type });

         dataSpirvType: *Type_Info;
         dataSSAId := GenerateInstructions(data, arguments[1], general, function, currentFunction, spirvType = *dataSpirvType);
         assert(dataSpirvType != null && dataSpirvType.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) dataSpirvType).storageClass == .CallableDataKHR, "the data of % is the address of a @% variable. loc: %", identifierName, CALLABLE_DATA_QUALIFIER, GetLocationString(node));

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ExecuteCallableKHR, sbtIndexSSAId, dataSSAId);
         RETURN(0, null);
      }

      // OpControlBarrier Subgroup Subgroup AcquireRelease|UniformMemory|WorkgroupMemory|ImageMemory, like subgroupBarrier() in glsl
      case SUBGROUP_BARRIER_FUNCTION_NAME; {
         RequireCapability(data, .GroupNonUniform);
         scopeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx SpvScope.Subgroup, bitSize = 32 } });
         semantics := SpvMemorySemanticsMask.AcquireReleaseMask | .UniformMemoryMask | .WorkgroupMemoryMask | .ImageMemoryMask;
         semanticsSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx semantics, bitSize = 32 } });

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ControlBarrier, scopeSSAId, scopeSSAId, semanticsSSAId);
         RETURN(0, null);
      }

      case BARRIER_FUNCTION_NAME; {
         assert(data.shaderType == .Compute || data.shaderType == .Mesh || data.shaderType == .Task, "% only exists in compute, mesh and task shaders. loc: %", identifierName, GetLocationString(node));

         scopeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx SpvScope.Workgroup, bitSize = 32 } });
         semantics := SpvMemorySemanticsMask.AcquireReleaseMask | .WorkgroupMemoryMask;
         semanticsSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx semantics, bitSize = 32 } });

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ControlBarrier, scopeSSAId, scopeSSAId, semanticsSSAId);
         RETURN(0, null);
      }

      // OpReadClockKHR. the scope has to be a constant, and vulkan only has the subgroup and the device clock
      case SUBGROUP_CLOCK_FUNCTION_NAME; #through;
      case DEVICE_CLOCK_FUNCTION_NAME; {
         RequireCapability(data, .ShaderClockKHR);
         RequireExtension(data, "SPV_KHR_shader_clock");

         scope := ifx identifierName == SUBGROUP_CLOCK_FUNCTION_NAME then SpvScope.Subgroup else .Device;
         scopeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx scope, bitSize = 32 } });

         resultType := cast(*Type_Info) type_info(u64);
         resultSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ReadClockKHR, GetSSAId(data, .{ type = ._Type, _type = resultType }), resultSSAId, scopeSSAId);
         RETURN(resultSSAId, resultType);
      }

      // the scope is the device for buffer memory and the workgroup for workgroup variables. the memory semantics come from the last argument (see MemorySemantics)
      case ATOMIC_LOAD_FUNCTION_NAME;     #through;
      case ATOMIC_STORE_FUNCTION_NAME;    #through;
      case ATOMIC_ADD_FUNCTION_NAME;      #through;
      case ATOMIC_MIN_FUNCTION_NAME;      #through;
      case ATOMIC_MAX_FUNCTION_NAME;      #through;
      case ATOMIC_AND_FUNCTION_NAME;      #through;
      case ATOMIC_OR_FUNCTION_NAME;       #through;
      case ATOMIC_XOR_FUNCTION_NAME;      #through;
      case ATOMIC_EXCHANGE_FUNCTION_NAME; #through;
      case ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME; {
         argumentNodes := cpc.arguments_sorted;

         pointerSpirvType: *Type_Info;
         pointerSSAId := GenerateInstructions(data, argumentNodes[0], general, function, currentFunction, spirvType = *pointerSpirvType);
         assert(pointerSpirvType != null && pointerSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(node));
         tip := cast(*TypeInfoPointer) pointerSpirvType;
         assert(tip.storageClass == .PhysicalStorageBuffer || tip.storageClass == .Workgroup || tip.storageClass == .TaskPayloadWorkgroupEXT, "atomics are on buffer memory, workgroup variables or the task payload, not on % memory. loc: %", tip.storageClass, GetLocationString(node));
         if (identifierName != ATOMIC_LOAD_FUNCTION_NAME) AssertWritable(data, tip, node);
         assert(!IsUnionAddress(pointerSSAId), "atomics on a member of a union in % memory are not possible, it is not a pointer in spirv (its tag is, and so are the members of a union in buffer memory). loc: %", tip.storageClass, GetLocationString(node));

         valueType := tip.pointerTo;
         info, isNumeric := GetNumericInfo(valueType);
         isFloat := isNumeric && info.kind == .Float;
         assert(isNumeric && info.components == 1 && (info.kind == .Signed || info.kind == .Unsigned || info.kind == .Float) && (info.bitSize == 32 || info.bitSize == 64), "type: %, loc: %", TypeName(valueType), GetLocationString(node));
         if (!isFloat && info.bitSize == 64) data.usesInt64Atomics = true;

         scope := ifx tip.storageClass == .PhysicalStorageBuffer then SpvScope.Device else SpvScope.Workgroup;
         scopeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx scope, bitSize = 32 } });

         // the semantics argument has to be a constant, spirv wants the id of a constant
         semanticsNode := argumentNodes[argumentNodes.count - 1];
         semanticsValue, isConstant := EvaluateConstant(data, semanticsNode);
         assert(isConstant && semanticsValue.kind == .Int, "the semantics of % has to be a constant. loc: %", identifierName, GetLocationString(semanticsNode));
         semantics := cast(MemorySemantics) semanticsValue.bits;
         assert(identifierName != ATOMIC_LOAD_FUNCTION_NAME  || semantics == .Relaxed || semantics == .Acquire, "% cant be % (a load cant release). loc: %", identifierName, semantics, GetLocationString(semanticsNode));
         assert(identifierName != ATOMIC_STORE_FUNCTION_NAME || semantics == .Relaxed || semantics == .Release, "% cant be % (a store cant acquire). loc: %", identifierName, semantics, GetLocationString(semanticsNode));
         semanticsSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx SpirvMemorySemantics(semantics), bitSize = 32 } });

         // load and store are core for every type (floats need the shader*Float*Atomics feature of VK_EXT_shader_atomic_float)
         if (identifierName == ATOMIC_LOAD_FUNCTION_NAME) {
            resultSSAId := GetNextSSAId(data);
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .AtomicLoad, GetSSAId(data, .{ type = ._Type, _type = valueType }), resultSSAId, pointerSSAId, scopeSSAId, semanticsSSAId);
            RETURN(resultSSAId, valueType);
         }
         if (identifierName == ATOMIC_STORE_FUNCTION_NAME) {
            valueSSAId := GenerateInstructions(data, argumentNodes[1], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .AtomicStore, pointerSSAId, scopeSSAId, semanticsSSAId, valueSSAId);
            RETURN(0, null);
         }

         signed := info.kind == .Signed;
         op: SpvOp;
         if isFloat {
            // add, min and max are extensions (exchange is core). the language only declares the float overloads of these and of exchange
            if identifierName == {
               case ATOMIC_ADD_FUNCTION_NAME; {
                  op = .AtomicFAddEXT;
                  RequireCapability(data, ifx info.bitSize == 64 then SpvCapability.AtomicFloat64AddEXT else .AtomicFloat32AddEXT);
                  RequireExtension(data, "SPV_EXT_shader_atomic_float_add");
               }
               case ATOMIC_MIN_FUNCTION_NAME; #through;
               case ATOMIC_MAX_FUNCTION_NAME; {
                  op = ifx identifierName == ATOMIC_MIN_FUNCTION_NAME then SpvOp.AtomicFMinEXT else .AtomicFMaxEXT;
                  RequireCapability(data, ifx info.bitSize == 64 then SpvCapability.AtomicFloat64MinMaxEXT else .AtomicFloat32MinMaxEXT);
                  RequireExtension(data, "SPV_EXT_shader_atomic_float_min_max");
               }
               case ATOMIC_EXCHANGE_FUNCTION_NAME; op = .AtomicExchange;
               case; assert(false, "% doesnt exist for floats. loc: %", identifierName, GetLocationString(node));
            }
         } else {
            if identifierName == {
               case ATOMIC_ADD_FUNCTION_NAME;      op = .AtomicIAdd;
               case ATOMIC_MIN_FUNCTION_NAME;      op = ifx signed then SpvOp.AtomicSMin else .AtomicUMin;
               case ATOMIC_MAX_FUNCTION_NAME;      op = ifx signed then SpvOp.AtomicSMax else .AtomicUMax;
               case ATOMIC_AND_FUNCTION_NAME;      op = .AtomicAnd;
               case ATOMIC_OR_FUNCTION_NAME;       op = .AtomicOr;
               case ATOMIC_XOR_FUNCTION_NAME;      op = .AtomicXor;
               case ATOMIC_EXCHANGE_FUNCTION_NAME; op = .AtomicExchange;
               case ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME; op = .AtomicCompareExchange;
            }
         }

         valueTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = valueType });
         resultSSAId := GetNextSSAId(data);

         if (op == .AtomicCompareExchange) {
            // AtomicCompareExchange(pointer, comparator, value)
            comparatorSSAId := GenerateInstructions(data, argumentNodes[1], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
            valueSSAId := GenerateInstructions(data, argumentNodes[2], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
            // the semantics of when it doesnt store cant release (and cant be stronger than the ones of when it stores)
            unequal := ifx semantics == .AcquireRelease then MemorySemantics.Acquire else ifx semantics == .Release then MemorySemantics.Relaxed else semantics;
            unequalSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx SpirvMemorySemantics(unequal), bitSize = 32 } });
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, valueTypeSSAId, resultSSAId, pointerSSAId, scopeSSAId, semanticsSSAId, unequalSSAId, valueSSAId, comparatorSSAId);
         } else {
            valueSSAId := GenerateInstructions(data, argumentNodes[1], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, op, valueTypeSSAId, resultSSAId, pointerSSAId, scopeSSAId, semanticsSSAId, valueSSAId);
         }

         RETURN(resultSSAId, valueType);
      }

      case TRACE_RAY_FUNCTION_NAME; {
         assert(data.shaderType == .Rgen || data.shaderType == .Rchit || data.shaderType == .Rmiss, "% only exists in rgen, rchit and rmiss shaders. loc: %", identifierName, GetLocationString(node));

         // OpTraceRayKHR, its operands are the arguments
         operands: [..] Any;
         operands.allocator = temp;
         for arguments {
            if (header.arguments[it_index].name == TLAS_PARAMETER_NAME) {
               array_add(*operands, ac(GenerateTlasFromAddress(data, it, general, function, currentFunction)));
               continue;
            }

            // the payload is the address of the payload variable. its type is a pointer to RayPayloadKHR memory, not the type in the header (see IsTraceRayFunction)
            isPayload := it_index == arguments.count - 1;
            argumentType := ifx isPayload then GetNodeType(header.arguments[it_index]) else header.arguments[it_index].type;
            argumentSSAId := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = argumentType });
            array_add(*operands, ac(argumentSSAId));
         }

         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .TraceRayKHR, .. operands);
         RETURN(0, null);
      }
   }

   assert(!IsIntrinsicProcedure(header), "intrinsic function not yet implemetned! name: %", identifierName);

   // if code reached here then it means this is a user defined function.
   AddFunctionDependency(*functionDependencyTable, currentFunction, header);
   CreateFunctionDependencyEntryIfNotExists(*functionDependencyTable, header);

   returnType := GetNodeType(node);

   returnTypeIdentifier := GetReturnTypeIdentifier(xx header.type);
   resultSSAId := GetNextSSAId(data);

   operands: [..] Any;
   array_add(*operands, GetSSAId(data, returnTypeIdentifier));
   array_add(*operands, resultSSAId);
   array_add(*operands, GetSSAId(data, .{ type = .Function, function = header }));

   // the pointers into local variables that are copied for the call, the values are copied back after it (see GeneratePointerArgument)
   copies: [..] PointerArgumentCopy;
   copies.allocator = temp;

   // the arguments in the order of the parameters, the compiler puts named arguments in their place and fills in the default values
   assert(cpc.arguments_sorted.count == header.arguments.count, "varargs are not supported. loc: %", GetLocationString(node));
   AssertPointerArgumentsDontAlias(data, cpc, header);
   for argumentNode: cpc.arguments_sorted {
      if (table_contains(*data.arrayParameters, header.arguments[it_index])) continue; // the procedure uses the array variable (see BindArrayArguments)
      argumentType := GetNodeType(header.arguments[it_index]);

      isPointerParameter, pointerType := table_find(*data.pointerParameters, header.arguments[it_index]);
      if (isPointerParameter) {
         pointerSSAId, copy := GeneratePointerArgument(data, argumentNode, pointerType, general, function, currentFunction);
         if (copy.copySSAId != 0)  array_add(*copies, copy);
         array_add(*operands, ac(pointerSSAId));
         continue;
      }

      argumentSSAId := GenerateInstructions(data, argumentNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = argumentType });

      if (IsSmallArgument(argumentType)) {
         // need to copy

         storageClass := SpvStorageClass.Function;
         spirvType := GetPointerType(argumentType, storageClass);

         parameterVariableSSAId := GetNextSSAId(data);
         WriteSingleInstruction(
            general,
            .Variable,
            GetSSAId(data, .{ type = ._Type, _type = spirvType }),
            parameterVariableSSAId,
            storageClass
         );
         NoteBufferPointerDeclaration(data, parameterVariableSSAId, spirvType);

         Store(data, function, parameterVariableSSAId, argumentSSAId, storageClass, argumentType);

         argumentSSAId = parameterVariableSSAId;
      }

      array_add(*operands, ac(argumentSSAId));
   }

   if (data.isBlockReachable && data.deferStack.count > 0) {
      array_add(*data.callsWithPendingDefers, .{ callee = header, call = node, defer_ = data.deferStack[data.deferStack.count - 1] });
   }

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .FunctionCall,
      .. operands
   );

   for copies {
      valueSSAId := Load(data, function, .{ type = ._Type, _type = it.type }, it.copySSAId, SpvStorageClass.Function);
      Store(data, function, it.addressSSAId, valueSSAId, SpvStorageClass.Function, it.type);
   }

   if (returnTypeIdentifier.type == .Void) RETURN(resultSSAId, returnType);

   // a procedure with more than one return value returns a struct of them (see GetMultipleReturnType). the values are taken out of it by Code_Extracts.
   // when the call is used as an expression its value is the first value.
   procedureType := cast(*Type_Info_Procedure) header.type;
   if (procedureType.return_types.count > 1) {
      table_set(*data.multipleReturnValues, cpc, resultSSAId);

      firstType := GetMultipleReturnValueType(procedureType, 0);
      firstSSAId := EmitCompositeExtract(data, function, .{ type = ._Type, _type = firstType }, resultSSAId, .[0]);
      RETURN(firstSSAId, firstType);
   }

   RETURN(resultSSAId, returnTypeIdentifier._type);
}

GenerateLoopControl :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   clc := cast(*Code_Loop_Control) node;

   if #complete clc.control_type == {
      case .BREAK; #through;
      case .CONTINUE; {
         // the innermost loop, or the loop whose iterator is named (break i;)
         targetIndex := -1;
         for < data.loopStack {
            if (it.isMacro) continue;
            if (clc.target_ident == null || it.iteratorDeclaration == clc.target_ident.resolved_declaration) {
               targetIndex = it_index;
               break;
            }
         }
         assert(targetIndex != -1, "% is not inside a loop. loc: %", clc.control_type, GetLocationString(node));

         // the scopes inside the loop are exited
         GenerateDefers(data, data.loopStack[targetIndex].deferBase, general, function, currentFunction);
         GenerateLoopExit(data, targetIndex, clc.control_type == .CONTINUE, general, function);
         return 0;
      }

      case .REMOVE; {
         assert(false, "not yet implemented! please dont use this :)");
      }

      case; assert(false, "not yet implemented! type: %", clc.control_type);
   }

   assert(false, "didnt return!, node.kind: %, loc: %", node.kind, node.location);
   return 696969;
}

GenerateWhile :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cw := cast(*Code_While) node;

   headerLabelSSAId := GetNextSSAId(data);
   conditionLabelSSAId := GetNextSSAId(data);
   bodyLabelSSAId := GetNextSSAId(data);
   continueLabelSSAId := GetNextSSAId(data);
   mergeLabelSSAId := GetNextSSAId(data);

   // break and continue refer to the innermost loop
   loopData: LoopData = .{
      headerLabelSSAId     = headerLabelSSAId,
      conditionLabelSSAId  = conditionLabelSSAId,
      bodyLabelSSAId       = bodyLabelSSAId,
      continueLabelSSAId   = continueLabelSSAId,
      mergeLabelSSAId      = mergeLabelSSAId,
      deferBase            = data.deferStack.count,
   };
   if (cw.condition.kind == .DECLARATION) loopData.iteratorDeclaration = cast(*Code_Declaration) cw.condition;
   array_add(*data.loopStack, *loopData);

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, headerLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, headerLabelSSAId);

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .LoopMerge,
      mergeLabelSSAId,
      continueLabelSSAId,
      SpvLoopControlMask.MaskNone
   );

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, conditionLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, conditionLabelSSAId);

   conditionSSAId: SSAId;
   if (cw.condition.kind == .DECLARATION) {
      // while x := F() { ... }  x gets its value in every iteration, then it is the condition
      variableSpirvType: *Type_Info;
      variableSSAId := GenerateInstructions(data, cw.condition, general, function, currentFunction, spirvType = *variableSpirvType);
      assert(variableSpirvType != null && variableSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(cw.condition));
      variableType := (cast(*TypeInfoPointer) variableSpirvType).pointerTo;
      valueSSAId := Load(data, function, .{ type = ._Type, _type = variableType }, variableSSAId, SpvStorageClass.Function);
      conditionSSAId = ConvertValue(data, function, valueSSAId, variableType, cast(*Type_Info) bool, cw.condition);
   } else {
      // jai doesnt cast the condition of a while to bool like it does for an if
      conditionSSAId = GenerateInstructions(data, cw.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) bool });
   }
   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .BranchConditional,
      conditionSSAId,
      bodyLabelSSAId,
      mergeLabelSSAId
   );

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, bodyLabelSSAId);

   GenerateInstructions(data, cw.block, general, function, currentFunction);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, continueLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, continueLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, headerLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
   EndLoop(data, function);

   return 999999;
}

ImplicitThenValue :: struct {
   ssaId:     SSAId;
   spirvType: *Type_Info;
   isUsed:    bool; // the condition used it
}

//
// ifx x > 5 else 0;    without a then. jai doesnt give the condition but the part of it that is interesting, x (see without_then_block in how_to/025_ifx.jai, that says it is experimental).
// the metaprogram isnt told what it is (then_block is null), so this does what jai 0.3.003 does:
//    !x            x
//    x > y         x, but only for one comparison: in (x > y) == z it is x > y
//    F(x, y)       x, also if it is F(G(x)). if F has no arguments it is F()
//    the rest      itself, a && b and cast(bool) x too
// an implicit cast is not a part of it. the type of the ifx is known, so it is an error if this finds something of another type.
//
GetImplicitThen :: (ci: *Code_If) -> *Code_Node {
   node := ci.condition;
   comparisonFound := false;

   while true {
      node = SkipScopeAccess(node);
      if node.kind == {
         case .CAST;
            cc := cast(*Code_Cast) node;
            if (!(cc.cast_flags & .IS_IMPLICIT)) break;
            node = cc.expression;

         case .UNARY_OPERATOR;
            cuo := cast(*Code_Unary_Operator) node;
            if (cuo.operator_type != #char "!") break;
            node = cuo.subexpression;

         case .BINARY_OPERATOR;
            cbo := cast(*Code_Binary_Operator) node;
            isComparison := cbo.operator_type == #char "<" || cbo.operator_type == #char ">" || cbo.operator_type == .LESS_OR_EQUAL || cbo.operator_type == .GREATER_OR_EQUAL ||
                            cbo.operator_type == .IS_EQUAL || cbo.operator_type == .IS_NOT_EQUAL;
            if (!isComparison || comparisonFound) break;
            comparisonFound = true;
            node = cbo.left;

         case .PROCEDURE_CALL;
            cpc := cast(*Code_Procedure_Call) node;
            if (cpc.arguments_unsorted.count == 0) break;

            // it is evaluated before everything else in the condition (see GenerateIf). in F(b = x, a = G()); G is called before x is evaluated
            first := cpc.arguments_unsorted[0].expression;
            if (cpc.arguments_unsorted[0].name != null) {
               for cpc.arguments_unsorted  assert(!ContainsCall(it.expression), "ifx without then is not supported if its condition has named arguments with a call in them. write the then. loc: %", GetLocationString(ci));
            }
            node = first;

         case; break;
      }
   }

   isTypeRight := node.kind == .LITERAL || (node.type != null && CompareType(ConvertJaiTypeIfNecessary(node.type, string.[]), ConvertJaiTypeIfNecessary(ci.type, string.[])));
   assert(isTypeRight, "it is not clear what the value of this ifx without then is. write the then. loc: %", GetLocationString(ci));
   return node;
}

GenerateIf :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   ci := cast(*Code_If) node;

   if (ci.if_flags & .IS_STATIC) {
      // #if doesnt create a scope, so the defers in it are for the enclosing scope
      takenBlock := GetStaticIfTakenBlock(ci);
      if (takenBlock != null) {
         for takenBlock.statements {
            if (!data.isBlockReachable) break; // see GenerateBlock
            GenerateInstructions(data, it, general, function, currentFunction);
         }
      }
      return 0;
   }

   if (ci.if_flags & .IS_SWITCH_STATEMENT) {
      GenerateSwitch(data, ci, general, function, currentFunction);
      return 0;
   }

   // only the chosen branch is evaluated:
   //    result: T;
   //    if condition  result = then; else result = else;
   // without else the else is the default value of the type, without then see GetImplicitThen. if it has no value (ifx a then F();) it is an if.
   if ((ci.if_flags & .IS_IFX) && GetNodeType(node).type != .VOID) {
      resultType := GetNodeType(node);
      assert(ci.then_block == null || ci.then_block.statements.count == 1, "the then of an ifx can only be one expression. loc: %", GetLocationString(node));
      assert(ci.else_block == null || ci.else_block.statements.count == 1, "the else of an ifx can only be one expression. loc: %", GetLocationString(node));

      variableType := GetFunctionStorageClassType(resultType);
      storageClass := SpvStorageClass.Function;
      resultVariableSSAId := GetNextSSAId(data);
      WriteSingleInstruction(
         general,
         .Variable,
         GetSSAId(data, .{ type = ._Type, _type = GetPointerType(variableType, storageClass) }),
         resultVariableSSAId,
         storageClass
      );
      NoteBufferPointerDeclaration(data, resultVariableSSAId, GetPointerType(variableType, storageClass));

      // like jai, the value is what it was before the condition was evaluated (F can change x in ifx F(x) else y), and it is evaluated once
      implicitThenNode: *Code_Node;
      implicitThen: ImplicitThenValue;
      if (ci.then_block == null) {
         implicitThenNode = GetImplicitThen(ci);
         implicitThen.ssaId = GenerateInstructions(data, implicitThenNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = ifx implicitThenNode.kind == .LITERAL then resultType else null }, spirvType = *implicitThen.spirvType);
         assert(implicitThen.spirvType != null, "loc: %", GetLocationString(node));
         TableAdd(*data.implicitThenValues, implicitThenNode, implicitThen);
      }

      conditionSSAId := GenerateInstructions(data, ci.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) bool });

      if (implicitThenNode != null) {
         _, value := table_remove(*data.implicitThenValues, implicitThenNode);
         assert(value.isUsed || !ContainsCall(implicitThenNode), "the value of this ifx without then has a call that would be evaluated twice. write the then. loc: %", GetLocationString(node));
      }

      thenLabelSSAId := GetNextSSAId(data);
      elseLabelSSAId := GetNextSSAId(data);
      endLabelSSAId := GetNextSSAId(data);

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SelectionMerge, endLabelSSAId, SpvSelectionControlMask.MaskNone);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, conditionSSAId, thenLabelSSAId, elseLabelSSAId);

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, thenLabelSSAId);
      thenSSAId: SSAId;
      if (ci.then_block != null)  thenSSAId = GenerateInstructions(data, ci.then_block.statements[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = variableType });
      else                        thenSSAId = ConvertValue(data, function, implicitThen.ssaId, implicitThen.spirvType, variableType, node);
      Store(data, function, resultVariableSSAId, thenSSAId, SpvStorageClass.Function, variableType);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, endLabelSSAId);

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, elseLabelSSAId);
      elseSSAId: SSAId;
      if (ci.else_block != null)  elseSSAId = GenerateInstructions(data, ci.else_block.statements[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = variableType });
      else                        elseSSAId = ConvertValue(data, function, GenerateDefaultValueWithPointers(data, general, function, currentFunction, resultType), resultType, variableType, node);
      Store(data, function, resultVariableSSAId, elseSSAId, SpvStorageClass.Function, variableType);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, endLabelSSAId);

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, endLabelSSAId);
      resultSSAId := Load(data, function, .{ type = ._Type, _type = variableType }, resultVariableSSAId, SpvStorageClass.Function);

      RETURN(resultSSAId, variableType);
   }

   assert(ci.condition != null);
   assert(ci.then_block != null);

   conditionSSAId := GenerateInstructions(data, ci.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) bool });

   thenLabelSSAId := GetNextSSAId(data);
   endLabelSSAId := GetNextSSAId(data);
   elseLabelSSAId := ifx ci.else_block == null then endLabelSSAId else GetNextSSAId(data);

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .SelectionMerge,
      endLabelSSAId,
      SpvSelectionControlMask.MaskNone
   );

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .BranchConditional,
      conditionSSAId,
      thenLabelSSAId,
      elseLabelSSAId
   );

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .Label,
      thenLabelSSAId
   );
   GenerateInstructions(data, ci.then_block, general, function, currentFunction);
   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .Branch,
      endLabelSSAId
   );

   if (ci.else_block != null) {
      WriteSingleInstructionIfReachable(
         function,
         *data.isBlockReachable,
         .Label,
         elseLabelSSAId
      );
      GenerateInstructions(data, ci.else_block, general, function, currentFunction);
      WriteSingleInstructionIfReachable(
         function,
         *data.isBlockReachable,
         .Branch,
         endLabelSSAId
      );
   }

   WriteSingleInstructionIfReachable(
      function,
      *data.isBlockReachable,
      .Label,
      endLabelSSAId
   );

   return 321321; // doesnt matter since if doesnt return. need to update this when i implement ifx.
}

GenerateReturn :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cr := cast(*Code_Return) node;
   // return,macro_constant is the only return of its macro. it is the last statement of the expansion, which is inlined (see the macro case of .PROCEDURE_CALL).
   // it is here if the macro is expanded as one that can return early: it calls a macro with code that has a return
   assert(!(cr.return_flags & .MACRO_CONSTANT), "return,macro_constant in a macro that gives code with a return to another macro is not supported. loc: %", GetLocationString(node));

   //
   // the return is from a macro (depth > 0) or from the procedure (depth 0), see GetReturnDepth.
   // a return from a macro is a break out of the loop its expansion is put in (see the macro case of .PROCEDURE_CALL). the loops and macros between are exited too (see GenerateLoopExit).
   //
   depth := GetReturnDepth(data, cr);
   if (depth > 0) {
      macroReturn: *MacroReturnData;
      for * data.macroReturns  if (it.depth == depth) macroReturn = it;
      assert(macroReturn != null, "this return is from a macro that is not expanded as one that can return early (the return is in code given to another macro, or inserted with a string or a constant). loc: %", GetLocationString(node));

      if (macroReturn.resultVariableSSAId != 0) {
         assert(cr.arguments_unsorted.count == 1, "loc: %", GetLocationString(node));
         valueSSAId := GenerateInstructions(data, cr.arguments_unsorted[0].expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = macroReturn.resultType });
         Store(data, function, macroReturn.resultVariableSSAId, valueSSAId, SpvStorageClass.Function, macroReturn.resultType);
      }

      // the defers of the macro (and of the macros inside it) run after the value is evaluated
      GenerateDefers(data, data.macroDeferBases[depth - 1], general, function, currentFunction);
      GenerateLoopExit(data, macroReturn.loopIndex, false, general, function);
      return 543543;
   }

   // a return from the procedure. if it is inside macros, all of their defers run (they are in deferStack)

   if (currentFunction == data.entryFunction) {
      // the return values are evaluated before the defers run
      if data.shaderType == {
         case .Task; #through;
         case .Mesh; #through;
         case .Compute; #through;
         case .Rgen; #through;
         case .Rchit; #through;
         case .Rmiss; #through;
         case .Rahit; #through;
         case .Rint; #through;
         case .Rcall;
            assert(cr.arguments_unsorted.count == 0, "% shader cant return a value. loc: %", data.shaderType, GetLocationString(node));
            GenerateDefers(data, 0, general, function, currentFunction);

            // a defer can be what ends the invocation
            if (data.shaderType == .Task && data.isBlockReachable) {
               assert(false, "a task shader cant return, every invocation has to end with %. it is undefined behaviour if one doesnt. loc: %", EMIT_MESH_TASKS_NAME, GetLocationString(node));
            }

            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Return);

         case .Fragment;
            // the values in the order of the outputs (return b = x, a = y; is in the order of the source in arguments_unsorted). jai evaluates them in that order too.
            assert(cr.arguments_sorted.count == data.fragmentOutputIdentifiers.count, "cr.arguments_sorted.count: %, data.fragmentOutputIdentifiers.count: %", cr.arguments_sorted.count, data.fragmentOutputIdentifiers.count);

            for cr.arguments_sorted {
               outputType := data.fragmentOutputIdentifiers[it_index].variable.declaration.type;
               ssaId := GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = outputType });
               WriteSingleInstructionIfReachable(
                  function,
                  *data.isBlockReachable,
                  .Store,
                  GetSSAId(data, data.fragmentOutputIdentifiers[it_index]),
                  ssaId
               );
            }

            GenerateDefers(data, 0, general, function, currentFunction);
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Return);

         case; assert(false, "not yet implemented! type: %", data.shaderType);
      }
   } else {
      returnTypeIdentifier := GetReturnTypeIdentifier(xx currentFunction.type);

      // related to the comment in GetReturnTypeIdentifier
      // assert(returnTypeIdentifier.type == ._Type);

      // if (CompareType(returnTypeIdentifier._type, cast(*Type_Info) void)) {
      if (returnTypeIdentifier.type == .Void) {
         GenerateDefers(data, 0, general, function, currentFunction);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Return);
      } else if ((cast(*Type_Info_Procedure) currentFunction.type).return_types.count > 1) {
         // the values are put in a struct, see GetMultipleReturnType
         procedureType := cast(*Type_Info_Procedure) currentFunction.type;
         assert(cr.arguments_sorted.count == procedureType.return_types.count, "count: %, loc: %", cr.arguments_sorted.count, GetLocationString(node));

         values := NewArray(cr.arguments_sorted.count, SSAId);
         valueTypes := NewArray(cr.arguments_sorted.count, *Type_Info);
         for cr.arguments_sorted {
            valueTypes[it_index] = GetMultipleReturnValueType(procedureType, it_index);
            values[it_index] = GenerateInstructions(data, it, general, function, currentFunction, .{ spirvShouldHaveBeenType = valueTypes[it_index] });
         }

         resultSSAId := EmitStructOrArray(data, function, returnTypeIdentifier._type, values, valueTypes);
         GenerateDefers(data, 0, general, function, currentFunction);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ReturnValue, resultSSAId);
      } else {
         assert(cr.arguments_unsorted.count == 1, "count: %", cr.arguments_unsorted.count);

         returnArgumentNode := cr.arguments_unsorted[0].expression;
         returnType := returnTypeIdentifier._type;

         // the value is evaluated before the defers run
         returnArgumentSSAId := GenerateInstructions(data, returnArgumentNode, general, function, currentFunction, .{ spirvShouldHaveBeenType = returnType });
         GenerateDefers(data, 0, general, function, currentFunction);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ReturnValue, returnArgumentSSAId);
      }
   }

   return 543543; // return doesnt return any ssa id
}

GenerateFor :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cf := cast(*Code_For) node;

   // a for_expansion, a macro
   if (cf.macro_expansion_procedure_call != null) {
      array_add(*data.forExpansionCalls, cf.macro_expansion_procedure_call);
      defer data.forExpansionCalls.count -= 1;
      GenerateInstructions(data, cf.macro_expansion_procedure_call, general, function, currentFunction);
      return 0;
   }

   nodes := GetForLoopNodes(data, cf);
   isRange := cf.iteration_expression_right != null;
   reverse := (cf.for_flags & .REVERSE) != 0;

   itType := GetNodeType(cf.ident_decl);
   isPointerLoop := (cf.for_flags & .POINTER) != 0;
   itSSAId: SSAId;
   if (!isPointerLoop) itSSAId = GenerateInstructions(data, cf.ident_decl, general, function, currentFunction);
   boolTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) bool });

   // only for arrays
   indexType: *Type_Info;
   indexSSAId, indexOne, indexZero, indexTypeSSAId: SSAId;
   indexInfo: NumericInfo;
   if (!isRange) {
      indexType = GetNodeType(nodes.indexDeclaration);
      indexSSAId = GenerateInstructions(data, nodes.indexDeclaration, general, function, currentFunction);

      indexIsNumeric: bool;
      indexInfo, indexIsNumeric = GetNumericInfo(indexType);
      assert(indexIsNumeric && (indexInfo.kind == .Signed || indexInfo.kind == .Unsigned), "type: %, loc: %", indexType.*, GetLocationString(node));
      indexOne = GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = indexInfo.kind == .Unsigned, value._s64 = 1, bitSize = indexInfo.bitSize } });
      indexZero = GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = indexInfo.kind == .Unsigned, value._s64 = 0, bitSize = indexInfo.bitSize } });
      indexTypeSSAId = GetSSAId(data, .{ type = ._Type, _type = indexType });
   }

   //
   // like the cpu backend of jai:
   //    - the bound a range ends at (the end, or the start for "for <") is read in every iteration if it is a local variable, otherwise it is evaluated once.
   //      the other bound is the first value of it, it is evaluated once.
   //    - the array is evaluated once (see LoopBase). the count of an array view is read in every iteration (for "for <" it is read once, for the first index)
   //
   startSSAId, endSSAId, countSSAId: SSAId;
   itInfo: NumericInfo;
   rereadBound := false;
   if (isRange) {
      itIsNumeric: bool;
      itInfo, itIsNumeric = GetNumericInfo(itType);
      assert(itIsNumeric && (itInfo.kind == .Signed || itInfo.kind == .Unsigned), "range must be of integers. type: %, loc: %", itType.*, GetLocationString(node));

      startSSAId = GenerateInstructions(data, cf.iteration_expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = itType });
      endSSAId = GenerateInstructions(data, cf.iteration_expression_right, general, function, currentFunction, .{ spirvShouldHaveBeenType = itType });
      rereadBound = IsRereadRangeBound(data, ifx reverse then cf.iteration_expression else cf.iteration_expression_right);

      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, itSSAId, ifx reverse then endSSAId else startSSAId);
   } else {
      loopBase := table_find_pointer(*data.loopBases, nodes.baseDeclaration);
      assert(loopBase != null);

      if (loopBase.isLValue) {
         addressSpirvType: *Type_Info;
         loopBase.addressSSAId = GenerateInstructions(data, cf.iteration_expression, general, function, currentFunction, .{ isLValue = true }, spirvType = *addressSpirvType);
         assert(addressSpirvType != null && addressSpirvType.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) addressSpirvType).storageClass == loopBase.storageClass, "loc: %", GetLocationString(cf.iteration_expression));
      } else {
         loopBase.addressSSAId = MaterializeValue(data, function, cf.iteration_expression, currentFunction);
      }

      tia := cast(*Type_Info_Array) GetNodeType(cf.iteration_expression);
      if (tia.array_type == .FIXED) {
         countSSAId = GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = indexInfo.kind == .Unsigned, value._s64 = tia.array_count, bitSize = indexInfo.bitSize } });
      } else if (reverse) {
         countSSAId = GenerateInstructions(data, nodes.count, general, function, currentFunction, .{ spirvShouldHaveBeenType = indexType });
      }

      if (reverse) {
         lastSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .ISub, indexTypeSSAId, lastSSAId, countSSAId, indexOne);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, indexSSAId, lastSSAId);
      } else {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, indexSSAId, indexZero);
      }
   }

   headerLabelSSAId := GetNextSSAId(data);
   conditionLabelSSAId := GetNextSSAId(data);
   bodyLabelSSAId := GetNextSSAId(data);
   continueLabelSSAId := GetNextSSAId(data);
   mergeLabelSSAId := GetNextSSAId(data);

   loopData: LoopData = .{
      headerLabelSSAId     = headerLabelSSAId,
      conditionLabelSSAId  = conditionLabelSSAId,
      bodyLabelSSAId       = bodyLabelSSAId,
      continueLabelSSAId   = continueLabelSSAId,
      mergeLabelSSAId      = mergeLabelSSAId,
      deferBase            = data.deferStack.count,
      iteratorDeclaration  = cf.ident_decl,
   };
   array_add(*data.loopStack, *loopData);

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, headerLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, headerLabelSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .LoopMerge, mergeLabelSSAId, continueLabelSSAId, SpvLoopControlMask.MaskNone);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, conditionLabelSSAId);

   // condition
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, conditionLabelSSAId);
   conditionSSAId := GetNextSSAId(data);
   if (isRange) {
      // a local variable is read again
      if (rereadBound) {
         if (reverse) startSSAId = GenerateInstructions(data, cf.iteration_expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = itType });
         else         endSSAId = GenerateInstructions(data, cf.iteration_expression_right, general, function, currentFunction, .{ spirvShouldHaveBeenType = itType });
      }

      itValueSSAId := Load(data, function, .{ type = ._Type, _type = itType }, itSSAId, SpvStorageClass.Function);
      if (reverse) {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, GetComparisonOp(.GREATER_OR_EQUAL, itInfo.kind), boolTypeSSAId, conditionSSAId, itValueSSAId, startSSAId);
      } else {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, GetComparisonOp(.LESS_OR_EQUAL, itInfo.kind), boolTypeSSAId, conditionSSAId, itValueSSAId, endSSAId);
      }
   } else {
      // the count of an array view is read in every iteration
      if (!reverse && nodes.count != null) countSSAId = GenerateInstructions(data, nodes.count, general, function, currentFunction, .{ spirvShouldHaveBeenType = indexType });

      indexValueSSAId := Load(data, function, .{ type = ._Type, _type = indexType }, indexSSAId, SpvStorageClass.Function);
      if (reverse) {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, GetComparisonOp(.GREATER_OR_EQUAL, indexInfo.kind), boolTypeSSAId, conditionSSAId, indexValueSSAId, indexZero);
      } else {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, GetComparisonOp(#char "<", indexInfo.kind), boolTypeSSAId, conditionSSAId, indexValueSSAId, countSSAId);
      }
   }
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, conditionSSAId, bodyLabelSSAId, mergeLabelSSAId);

   // body
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, bodyLabelSSAId);
   if (!isRange && !isPointerLoop) {
      elementSSAId := GenerateInstructions(data, nodes.element, general, function, currentFunction, .{ spirvShouldHaveBeenType = itType });
      Store(data, function, itSSAId, elementSSAId, SpvStorageClass.Function, itType);
   }

   // it of a for * loop is the address of the element, computed once in each iteration (changing it_index in the loop doesnt change it)
   if (isPointerLoop) {
      address: PointerValue;
      address.ssaId = GenerateInstructions(data, nodes.element, general, function, currentFunction, .{ isLValue = true }, spirvType = *address.spirvType);
      assert(address.spirvType != null && address.spirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(cf));
      table_set(*data.pointerValues, cf.ident_decl, address);
   }
   GenerateInstructions(data, cf.block, general, function, currentFunction);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, continueLabelSSAId);

   // continue
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, continueLabelSSAId);
   continuesSSAId: SSAId;
   {
      step := ifx reverse then SpvOp.ISub else SpvOp.IAdd;

      if (!isRange) {
         indexValueSSAId := Load(data, function, .{ type = ._Type, _type = indexType }, indexSSAId, SpvStorageClass.Function);
         nextIndexSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, step, indexTypeSSAId, nextIndexSSAId, indexValueSSAId, indexOne);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, indexSSAId, nextIndexSSAId);
      } else {
         itOne := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = itInfo.kind == .Unsigned, value._s64 = 1, bitSize = itInfo.bitSize } });
         itValueSSAId := Load(data, function, .{ type = ._Type, _type = itType }, itSSAId, SpvStorageClass.Function);
         nextItSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, step, GetSSAId(data, .{ type = ._Type, _type = itType }), nextItSSAId, itValueSSAId, itOne);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, itSSAId, nextItSSAId);

         // like jai: a loop over an unsigned range ends if the step goes past the end of the type (0..U32_MAX, or "for < 0..n"), a signed one wraps and goes on
         if (itInfo.kind == .Unsigned) {
            itZero := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._s64 = 0, bitSize = itInfo.bitSize } });
            continuesSSAId = GetNextSSAId(data);
            WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .INotEqual, boolTypeSSAId, continuesSSAId, ifx reverse then itValueSSAId else nextItSSAId, itZero);
         }
      }
   }
   if (continuesSSAId != 0) WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .BranchConditional, continuesSSAId, headerLabelSSAId, mergeLabelSSAId);
   else                     WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, headerLabelSSAId);

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
   EndLoop(data, function);
   return 0;
}

// writes the OpVariable of a declaration, without giving it a value
DeclareVariable :: (data: *CompilationData, cd: *Code_Declaration, general: *BuilderType) {
   variableIdentifier: Identifier = .{ type = .Variable, variable.declaration = cd };
   variableSSAId := GetSSAId(data, variableIdentifier);
   storageClass := GetVariableStorageClass(data, variableIdentifier);
   pointerTypeIdentifier := GetPointerTypeIdentifier(GetNodeType(cd), storageClass);

   // a declaration can be generated more than once (if it is in a deferred block), it is declared once
   if (table_contains(*data.declaredVariables, cd)) {
   } else if (DeclareNotedVariable(data, cd, variableIdentifier)) {
      // it gets written to "Types, variables and constants" section.
   } else if (data.isBlockReachable) {
      TableAdd(*data.declaredVariables, cd, .{});

      // cant be untyped (VUID-StandaloneSpirv-OpTypeUntypedPointerKHR-11417)
      operands: [..] Any;
      array_add(*operands, GetSSAId(data, pointerTypeIdentifier));
      array_add(*operands, variableSSAId);
      array_add(*operands, storageClass);

      #if SPIRV_BUILDER_TYPE == .String {
         print_to_builder(general, "; %\n", GetVariableName(variableIdentifier));
      }

      WriteSingleInstruction(
         general,
         .Variable,
         .. operands
      );
      NoteBufferPointerDeclaration(data, variableSSAId, pointerTypeIdentifier._type);
   }
}

GenerateDeclaration :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cd := cast(*Code_Declaration) node;

   // a local constant (X :: 5, or a macro parameter whose argument is constant) doesnt need a variable.
   // identifiers that refer to it use its value directly. see the .IDENT case
   // X :: Macro(); (the macro has a return,macro_constant) is constant, but jai expands the macro here: what it does happens here, once.
   if (cd.flags & .IS_CONSTANT) {
      if (IsMacroCall(cd.expression)) GenerateInstructions(data, cd.expression, general, function, currentFunction);
      return 0;
   }

   // a macro parameter that is given an array that cant be viewed is the array variable, identifiers that refer to it use the array (see BindArrayMacroParameter)
   if (table_contains(*data.arrayParameters, cd)) return 0;

   // a macro parameter that is a pointer. the argument is generated with its own type: if it points to a payload, a workgroup or a local variable
   // spirv doesnt allow storing it so the parameter is the pointer itself (see PointerValue). a pointer to buffer memory is an ordinary variable.
   macroPointerArgumentSSAId: SSAId;
   if (IsMacroPointerParameter(cd)) {
      argumentSpirvType: *Type_Info;
      argumentSSAId := GenerateInstructions(data, cd.expression, general, function, currentFunction, .{ isPointerArgument = true }, spirvType = *argumentSpirvType);
      assert(argumentSpirvType != null && argumentSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(node));

      if ((cast(*TypeInfoPointer) argumentSpirvType).storageClass != .PhysicalStorageBuffer) {
         table_set(*data.pointerValues, cd, .{ ssaId = argumentSSAId, spirvType = argumentSpirvType });
         return 0;
      }

      macroPointerArgumentSSAId = ConvertValue(data, function, argumentSSAId, argumentSpirvType, GetNodeType(cd), node);
   }

   variableIdentifier: Identifier = .{ type = .Variable, variable.declaration = cd };
   variableSSAId := GetSSAId(data, variableIdentifier);

   isShared := IsWorkgroupVariable(cd) || IsTaskPayloadVariable(cd);

   variableType := GetNodeType(node);

   storageClass := GetVariableStorageClass(data, variableIdentifier);
   variableTypeIdentifier: Identifier = .{ type = ._Type, _type = variableType };
   pointerTypeIdentifier := GetPointerTypeIdentifier(variableType, storageClass);

   // the value is stored where the declaration is, not given as the initializer of OpVariable.
   // the initializer is applied once when the function starts but a declaration inside a loop must be initialized in every iteration.
   assert(cd.expression == null || !IsRayQueryOrHitObject(variableType), "a % cant be copied, declare it and give its address to the functions that use it. loc: %", TypeName(variableType), GetLocationString(node));
   if (cd.expression != null) {
      expressionType := GetNodeType(cd.expression);

      // in the declaration apperantly i dont need to explicitly say the literalShouldHaveBeenType because jai does convert in this case.
      // but since i cant rely on it because it looks unstable and unfinished im gonna pass the literalShouldHaveBeenType
      //    - apila, 07/05/26
      expressionSSAId := macroPointerArgumentSSAId;
      if (expressionSSAId == 0)  expressionSSAId = GenerateInstructions(data, cd.expression, general, function, currentFunction, .{ spirvShouldHaveBeenType = variableType });

      Store(data, function, variableSSAId, expressionSSAId, storageClass, variableType);
   } else if (!(cd.flags & .IS_UNINITIALIZED) && !IsNotedInputVariable(cd) && !isShared && !IsRayQueryOrHitObject(variableType)) {
      // like jai, a declaration without a value gets the default values of the struct, or zero.
      // (IS_UNINITIALIZED is "---" and also the iterators of for loops. the incoming payload is the input of the shader.
      // a workgroup variable or the task payload is shared by all the invocations of the workgroup, they would all initialize it.)
      defaultSSAId := GenerateDefaultValue(data, general, function, currentFunction, variableType);
      Store(data, function, variableSSAId, defaultSSAId, storageClass, variableType);
   }

   DeclareVariable(data, cd, general);

   if (identifierOut != null) identifierOut.* = variableIdentifier;
   RETURN(variableSSAId, pointerTypeIdentifier._type);
}

GenerateCast :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   cc := cast(*Code_Cast) node;

   // cast(T) *x is x. see IsCastOfAddressToPointee
   if (IsCastOfAddressToPointee(cc)) {
      valueSpirvType: *Type_Info;
      valueSSAId := GenerateInstructions(data, (cast(*Code_Unary_Operator) cc.expression).subexpression, general, function, currentFunction, additionalData, lValueOut, *valueSpirvType, lValueOutSpirvType, identifierOut);
      RETURN(valueSSAId, valueSpirvType);
   }

   castTo := GetNodeType(node);
   castFrom := GetNodeType(cc.expression);

   // a fixed array to an array view (jai inserts this cast when a fixed array is given to a [] parameter)
   if (IsArrayOfType(castTo, .VIEW) && IsArrayOfType(castFrom, .FIXED)) {
      viewSSAId := GenerateArrayViewOfFixedArray(data, cc.expression, castTo, castFrom, general, function, currentFunction);
      RETURN(viewSSAId, castTo);
   }

   expressionSSAId := GenerateInstructions(data, cc.expression, general, function, currentFunction);

   if (cc.cast_flags & .AS) {
      assert(castFrom.type == TYPE_INFO_POINTER_TAG && castTo.type == TYPE_INFO_POINTER_TAG, "using a % as a % because of an #as member is not supported, only a pointer to it. write the member instead. loc: %", TypeName(cc.expression.type), TypeName(cc.type), GetLocationString(node));
      isAsPointer, memberPointerSSAId := ConvertPointerToAsMember(data, function, expressionSSAId, castFrom, castTo, node);
      assert(isAsPointer, "this cast of % to % because of an #as member is not supported. write the member instead. loc: %", TypeName(cc.expression.type), TypeName(cc.type), GetLocationString(node));
      RETURN(memberPointerSSAId, castTo);
   }

   // the vectors are structs for jai, a cast between them is cast,force. for structs jai reinterprets the bits, for scalars cast,force converts the value,
   // and what it will mean once vectors are real jai types isnt known. so a cast of a vector is an error: vectorcast converts each component, asuint, asint, asfloat reinterpret the bits.
   if (IsNumericVector(castTo) || IsNumericVector(castFrom)) {
      assert(false, "a cast of a vector is not supported (from % to %). use vectorcast(T, v) to convert each component, or asuint, asint, asfloat to reinterpret the bits. loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));
   }

   resultSpirvType: *Type_Info;
   resultSSAId := DoCast(data, function, castTo, castFrom, expressionSSAId, node, spirvType = *resultSpirvType);
   assert(resultSpirvType != null);

   RETURN(resultSSAId, resultSpirvType);
}

//
// Derived :: struct { x: s32; #as using base: Base; }
// a *Derived is converted to a *Base implicitly. it is the address of the member, which is not the address of the struct if the member isnt the first one.
// false if this is not such a conversion. (an explicit cast(*Base) is not, jai doesnt change the address there)
//
ConvertPointerToAsMember :: (data: *CompilationData, b: *BuilderType, ssaId: SSAId, fromType: *Type_Info, toType: *Type_Info, node: *Code_Node) -> bool, SSAId {
   if (fromType.type != TYPE_INFO_POINTER_TAG || toType.type != TYPE_INFO_POINTER_TAG) return false, 0;
   from := cast(*TypeInfoPointer) fromType;
   to   := cast(*TypeInfoPointer) toType;

   structType := UnwindVariantsAllTheWay(GetDecoratedType(from.pointerTo));
   memberType := GetDecoratedType(to.pointerTo);
   if (structType.type != .STRUCT || structType == UnwindVariantsAllTheWay(memberType)) return false, 0;

   found, offset := GetOffsetOfAsMember(cast(*Type_Info_Struct) structType, memberType);
   if (!found) return false, 0;

   assert(from.storageClass == .PhysicalStorageBuffer && to.storageClass == .PhysicalStorageBuffer, "using a pointer to % as a pointer to % because of an #as member is only supported for pointers to buffer memory. loc: %", TypeName(structType), TypeName(memberType), GetLocationString(node));

   u64Type := cast(*Type_Info) u64;
   addressSSAId := EmitValue(data, b, .ConvertPtrToU, u64Type, ssaId);
   if (offset != 0) {
      offsetSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx offset, bitSize = 64 } });
      addressSSAId = EmitValue(data, b, .IAdd, u64Type, addressSSAId, offsetSSAId);
   }
   return true, EmitValue(data, b, .ConvertUToPtr, toType, addressSSAId);
}

// the offset of the #as member of this type (in bytes), it can be in another #as member. false if there is none
GetOffsetOfAsMember :: (tis: *Type_Info_Struct, type: *Type_Info) -> bool, int {
   for tis.members {
      if (!(it.flags & .AS)) continue;
      if (it.type == type) return true, it.offset_in_bytes;
   }

   for tis.members {
      if (!(it.flags & .AS) || it.type.type != .STRUCT) continue;
      found, offset := GetOffsetOfAsMember(cast(*Type_Info_Struct) it.type, type);
      if (found) return true, it.offset_in_bytes + offset;
   }

   return false, 0;
}

// an array view of a fixed array is { array.count, *array[0] }. the data of a view is a buffer pointer, so the array must be in buffer memory.
// a mesh output, a workgroup or a local array cant be viewed, a [] parameter that is given one is the array itself (see BindArrayArguments).
GenerateArrayViewOfFixedArray :: (data: *CompilationData, arrayNode: *Code_Node, viewType: *Type_Info, arrayType: *Type_Info, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> SSAId {
   ArrayCantBeViewed :: (what: string) #expand {
      assert(false, "an array view cant point to %, only to an array in a buffer. a mesh output, a workgroup array or a local array can be given to a [] parameter of a macro if it is a variable (a mesh output or a workgroup array also to a [] parameter of a procedure). loc: %", what, GetLocationString(arrayNode));
   }

   // a constant (TABLE :: f32.[...]) doesnt exist in memory
   if (!IsLValueExpression(data, arrayNode)) ArrayCantBeViewed("a value that is not in memory");

   arrayPointerSpirvType: *Type_Info;
   arrayPointerSSAId := GenerateInstructions(data, arrayNode, general, function, currentFunction, .{ isLValue = true }, spirvType = *arrayPointerSpirvType);
   assert(arrayPointerSpirvType != null && arrayPointerSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(arrayNode));

   storageClass := (cast(*TypeInfoPointer) arrayPointerSpirvType).storageClass;
   if (storageClass != .PhysicalStorageBuffer) ArrayCantBeViewed(tprint("an array in % memory", storageClass));

   // the address of the array is the address of its first element
   dataPointerType := GetPointerType((cast(*Type_Info_Array) viewType).element_type, .PhysicalStorageBuffer);
   dataSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Bitcast, GetSSAId(data, .{ type = ._Type, _type = dataPointerType }), dataSSAId, arrayPointerSSAId);

   countSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = (cast(*Type_Info_Array) arrayType).array_count, bitSize = 64 } });

   viewSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .CompositeConstruct, GetSSAId(data, .{ type = ._Type, _type = viewType }), viewSSAId, countSSAId, dataSSAId);
   return viewSSAId;
}

// the left side of a compound assignment (x += y)
CompoundAssignmentTarget :: struct {
   addressSSAId: SSAId;
   addressType:  *TypeInfoPointer;
   valueSSAId:   SSAId; // the value before the assignment
   valueType:    *Type_Info;
}

GenerateCompoundAssignmentTarget :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> CompoundAssignmentTarget {
   target: CompoundAssignmentTarget;
   target.addressSSAId = U32_MAX;
   addressType: *Type_Info;
   target.valueSSAId = GenerateInstructions(data, node, general, function, currentFunction, lValueOut = *target.addressSSAId, spirvType = *target.valueType, lValueOutSpirvType = *addressType);

   assert(target.addressSSAId != U32_MAX && addressType != null && addressType.type == TYPE_INFO_POINTER_TAG, "this cant be assigned. loc: %", GetLocationString(node));
   target.addressType = cast(*TypeInfoPointer) addressType;
   AssertWritable(data, target.addressType, node);
   return target;
}

// the type the right side of a compound assignment is converted to: the type of the left side,
// except "vector op= scalar" where it is the component type of the vector (it is broadcast), and "pointer += integer" where it is u64 (see OffsetPointer)
GetCompoundAssignmentValueType :: (leftType: *Type_Info, rightType: *Type_Info, operatorType: Operator_Type, node: *Code_Node) -> *Type_Info {
   if (leftType.type == TYPE_INFO_POINTER_TAG) return cast(*Type_Info) u64;
   binaryOperator := GetOperatorFromCompoundAssignment(operatorType, node);
   if (IsShiftOrRotate(binaryOperator)) return leftType;

   leftInfo, leftIsNumeric := GetNumericInfo(leftType);
   rightInfo, rightIsNumeric := GetNumericInfo(rightType);
   isBroadcast := leftIsNumeric && rightIsNumeric && leftInfo.components > 1 && rightInfo.components == 1;
   return ifx isBroadcast then GetNumericType(leftInfo.kind, leftInfo.bitSize, 1) else leftType;
}

// target op= value. the value is of the type GetCompoundAssignmentValueType gives. returns the new value of the target
StoreCompoundAssignment :: (data: *CompilationData, function: *BuilderType, target: CompoundAssignmentTarget, valueSSAId: SSAId, valueType: *Type_Info, cbo: *Code_Binary_Operator) -> SSAId {
   resultSSAId: SSAId;
   resultType: *Type_Info;

   leftType := GetNodeType(cbo.left);
   if (leftType.type == TYPE_INFO_POINTER_TAG) {
      // p += n, p -= n (see OffsetPointer)
      assert(cbo.operator_type == .PLUS_ASSIGN || cbo.operator_type == .MINUS_ASSIGN, "loc: %", GetLocationString(cbo));
      assert(target.valueType != null && target.valueType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(cbo));
      resultSSAId = OffsetPointer(data, function, target.valueSSAId, cast(*TypeInfoPointer) target.valueType, valueSSAId, cbo.operator_type == .MINUS_ASSIGN, cbo);
      resultType = target.valueType;
   } else if (cbo.operator_type == .LOGICAL_AND_ASSIGN || cbo.operator_type == .LOGICAL_OR_ASSIGN) {
      // a, b &&= F(), G(); jai calls both, like it does for the other compound assignments. (b &&= G(); short circuits, it doesnt come here)
      resultType = cast(*Type_Info) bool;
      resultSSAId = EmitValue(data, function, ifx cbo.operator_type == .LOGICAL_AND_ASSIGN then SpvOp.LogicalAnd else .LogicalOr, resultType, target.valueSSAId, valueSSAId);
   } else {
      resultSSAId = DoBinaryArithmetic(data, function, leftType, target.valueSSAId, valueType, valueSSAId, GetOperatorFromCompoundAssignment(cbo.operator_type, cbo), cbo, spirvType = *resultType);
      assert(resultType != null, "loc: %", GetLocationString(cbo));
   }

   Store(data, function, target.addressSSAId, resultSSAId, target.addressType.storageClass, resultType);
   return resultSSAId;
}

// the variable an address expression starts from (a for a.b[i].c), null if it is something else. isThroughPointer is whether the memory is not in that variable, but where a pointer points to
GetVariableOfAddress :: (data: *CompilationData, node: *Code_Node) -> *Code_Declaration, bool {
   node = SkipScopeAccess(node);

   base: *Code_Node;
   if node.kind == {
      case .IDENT;
         ci := cast(*Code_Ident) node;
         isUsingAccess, usingAccess := table_find(*data.usingAccesses, ci);
         if (!isUsingAccess) return ci.resolved_declaration, false;
         variable, isThroughPointer := GetVariableOfAddress(data, usingAccess);
         return variable, isThroughPointer;

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;
         if (cbo.operator_type == #char "." || cbo.operator_type == .ARRAY_SUBSCRIPT) base = cbo.left;

      case .UNARY_OPERATOR;
         cuo := cast(*Code_Unary_Operator) node;
         if (cuo.operator_type == .POSTFIX_DEREFERENCE || cuo.operator_type == .POINTER_DEREFERENCE) base = cuo.subexpression;
   }
   if (base == null) return null, true;

   variable, isThroughPointer := GetVariableOfAddress(data, base);
   baseType := UnwindVariantsAllTheWay(GetNodeType(base));
   return variable, isThroughPointer || baseType.type == TYPE_INFO_POINTER_TAG || IsArrayOfType(baseType, .VIEW);
}

//
// a, b += a;    one value for all the targets, and a target is stored before the value is given to the next one. what b gets is not clear in jai (0.3.003):
//    a scalar variable is the old a or the new a, depending on whether the address of a is taken somewhere in the procedure.
//    a vector is the new one (it is passed by reference), also in v.xy, u = v.yz;
// so it is an error. everything else (a member, an array element, an expression) is evaluated once before the first store, also in jai.
//
AssertValueIsNotATarget :: (data: *CompilationData, ccd: *Code_Compound_Declaration, source: *Code_Node) {
   if (!IsLValueExpression(data, source)) return;
   isVector := IsNumericVector(GetNodeType(source));
   isVariable := source.kind == .IDENT;
   if (!isVector && !isVariable) return;

   variable, isThroughPointer := GetVariableOfAddress(data, source);
   isStored := ccd.operator_type == 0 || ccd.operator_type == #char "=";
   if (isVariable && !isThroughPointer && isStored) return; // a, b = a; doesnt change a

   targets := ccd.comma_separated_assignment.arguments;
   for 0..targets.count - 2 { // there is no target after the last one
      if (targets[it].modifier == .DECLARE || (ccd.operator_type == 0 && targets[it].modifier != .ASSIGN)) continue;
      targetVariable, isTargetThroughPointer := GetVariableOfAddress(data, targets[it].node);
      canChange := (isThroughPointer && isTargetThroughPointer) || variable == targetVariable;
      assert(!canChange, "the value of this assignment can be changed by its first targets, and jai doesnt say if the next ones get the old or the new value. copy it to a variable first: x := a; a, b += x; loc: %", GetLocationString(source));
   }
}

//
//    a, b := x, y;      declares a and b
//    a, b = x, y;       all the values are evaluated, then they are stored from left to right. so b, a = a, b; swaps them
//    a, b += x, y;      the same, a target is loaded just before it is stored: a, a += 1, 2; adds 3
//    a, b += x;         x is evaluated once and it is the value of every target (see AssertValueIsNotATarget)
//    a, b += F();       F returns a value for each target
//    c:, a += x, y;     declares c, it is x (nothing is added to it)
//    c, a= := x, y;     declares c and assigns a
//
GenerateCompoundDeclaration :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, additionalData: GenerateInstructionsData, lValueOut: *SSAId, spirvType: **Type_Info, lValueOutSpirvType: **Type_Info, identifierOut: *Identifier) -> SSAId {
   ccd := cast(*Code_Compound_Declaration) node;
   source := ccd.declaration_properties.expression;
   targets := ccd.comma_separated_assignment.arguments;

   onlyDeclares := ccd.operator_type == 0;
   for targets  if (it.modifier == .ASSIGN) onlyDeclares = false;

   if (onlyDeclares) {
      if (source != null && source.kind == .PROCEDURE_CALL) GenerateInstructions(data, source, general, function, currentFunction);

      for targets {
         assert(it.node.kind == .IDENT, "kind: %, loc: %", it.node.kind, GetLocationString(it.node));
         GenerateInstructions(data, (cast(*Code_Ident) it.node).resolved_declaration, general, function, currentFunction);
      }

      return 0;
   }

   Declares :: (target: Code_Comma_Separated_Argument, operatorType: Operator_Type) -> bool {
      return target.modifier == .DECLARE || (operatorType == 0 && target.modifier != .ASSIGN);
   }

   // the operator that is applied to a target, "=" if it is only stored
   GetTargetOperator :: (target: Code_Comma_Separated_Argument, operatorType: Operator_Type) -> Operator_Type {
      return ifx operatorType == 0 || Declares(target, operatorType) then cast(Operator_Type) #char "=" else operatorType;
   }

   // the type a value is converted to before it is given to its target
   GetValueType :: (target: Code_Comma_Separated_Argument, valueType: *Type_Info, caller := #scope_caller) -> *Type_Info #expand {
      data, ccd, node := caller.data, caller.ccd, caller.node;
      targetType := GetNodeType(target.node);
      operatorType := GetTargetOperator(target, ccd.operator_type);
      if (operatorType == #char "=") return targetType;

      cbo: Code_Binary_Operator;
      cbo.location = node.location;
      cbo.operator_type = GetOperatorFromCompoundAssignment(operatorType, node);
      AssertNotUserOperator(targetType, valueType, *cbo);
      return GetCompoundAssignmentValueType(targetType, valueType, operatorType, node);
   }

   assert(source != null, "loc: %", GetLocationString(node));

   values := NewArray(targets.count, SSAId,, temp);
   valueTypes := NewArray(targets.count, *Type_Info,, temp);
   valueNodes := NewArray(targets.count, *Code_Node,, temp);

   if (source.kind == .PROCEDURE_CALL) {
      header := GetHeaderFromCodeProcedureCall(cast(*Code_Procedure_Call) source);
      procedureType := cast(*Type_Info_Procedure) header.type;
      assert(procedureType.return_types.count >= targets.count, "loc: %", GetLocationString(node));

      GenerateInstructions(data, source, general, function, currentFunction);
      found, structSSAId := table_find(*data.multipleReturnValues, cast(*Code_Procedure_Call) source);
      assert(found, "the values of this call are not known. loc: %", GetLocationString(source));

      for targets {
         valueNodes[it_index] = source;
         valueTypes[it_index] = GetMultipleReturnValueType(procedureType, it_index);
         values[it_index] = EmitCompositeExtract(data, function, .{ type = ._Type, _type = valueTypes[it_index] }, structSSAId, .[it_index]);
      }
   } else if (source.kind == .COMMA_SEPARATED_ARGUMENTS) {
      csa := cast(*Code_Comma_Separated_Arguments) source;
      assert(csa.arguments.count == targets.count, "loc: %", GetLocationString(node));

      for csa.arguments {
         valueNodes[it_index] = it.node;
         values[it_index] = GenerateInstructions(data, it.node, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetValueType(targets[it_index], GetNodeType(it.node)) }, spirvType = *valueTypes[it_index]);
      }
   } else {
      // one value for all the targets. a constant is generated in the type of each target, anything else is evaluated once
      AssertValueIsNotATarget(data, ccd, source);
      sourceType := GetNodeType(source);
      _, isConstant := EvaluateConstant(data, source);

      for targets {
         valueNodes[it_index] = source;
         if (isConstant) {
            values[it_index] = GenerateInstructions(data, source, general, function, currentFunction, .{ spirvShouldHaveBeenType = GetValueType(it, sourceType) }, spirvType = *valueTypes[it_index]);
         } else if (it_index == 0) {
            values[0] = GenerateInstructions(data, source, general, function, currentFunction, spirvType = *valueTypes[0]);
         } else {
            values[it_index] = values[0];
            valueTypes[it_index] = valueTypes[0];
         }
      }
   }

   for targets {
      operatorType := GetTargetOperator(it, ccd.operator_type);

      if (operatorType != #char "=") {
         valueType := GetValueType(it, valueTypes[it_index]);
         target := GenerateCompoundAssignmentTarget(data, it.node, general, function, currentFunction);
         valueSSAId := ConvertValue(data, function, values[it_index], valueTypes[it_index], valueType, it.node);

         cbo: Code_Binary_Operator;
         cbo.location = node.location;
         cbo.operator_type = operatorType;
         cbo.left = it.node;
         cbo.right = valueNodes[it_index];
         StoreCompoundAssignment(data, function, target, valueSSAId, valueType, *cbo);
         continue;
      }

      if (Declares(it, ccd.operator_type)) {
         assert(it.node.kind == .IDENT, "kind: %, loc: %", it.node.kind, GetLocationString(it.node));
         DeclareVariable(data, (cast(*Code_Ident) it.node).resolved_declaration, general);
      }

      targetSpirvType: *Type_Info;
      targetSSAId := GenerateInstructions(data, it.node, general, function, currentFunction, .{ isLValue = true }, spirvType = *targetSpirvType);
      assert(targetSpirvType != null && targetSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(it.node));
      tip := cast(*TypeInfoPointer) targetSpirvType;
      AssertWritable(data, tip, it.node);

      valueSSAId := ConvertValue(data, function, values[it_index], valueTypes[it_index], tip.pointerTo, it.node);
      Store(data, function, targetSSAId, valueSSAId, tip.storageClass, tip.pointerTo);
   }

   return 0;
}

// the memory a variable is in is given by its note. with another note next to it, it is not clear what is meant
HasStorageNote :: (cd: *Code_Declaration, name: string) -> bool {
   for cd.notes {
      if (it.text != name) continue;
      assert(cd.notes.count == 1, "% has % notes, a variable that is @% cant have another note. loc: %", cd.name, cd.notes.count, name, GetLocationString(cd));
      return true;
   }

   return false;
}

IsPayloadVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, RAY_PAYLOAD_QUALIFIER);
}

IsIncomingPayloadVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, INCOMING_RAY_PAYLOAD_QUALIFIER);
}

IsWorkgroupVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, WORKGROUP_QUALIFIER);
}

IsTaskPayloadVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, TASK_PAYLOAD_QUALIFIER);
}

IsHitAttributeVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, HIT_ATTRIBUTE_QUALIFIER);
}

IsCallableDataVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, CALLABLE_DATA_QUALIFIER);
}

IsIncomingCallableDataVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, INCOMING_CALLABLE_DATA_QUALIFIER);
}

IsHitObjectAttributeVariable :: (cd: *Code_Declaration) -> bool {
   return HasStorageNote(cd, HIT_OBJECT_ATTRIBUTE_QUALIFIER);
}

// the variables that are not private to an invocation (they are not in Function storage class), the note says which memory they are in.
// a global variable must be one of these, see the .IDENT case of DetermineCodeNodeTypes
IsNotedVariable :: (cd: *Code_Declaration) -> bool {
   return IsPayloadVariable(cd) || IsIncomingPayloadVariable(cd) || IsWorkgroupVariable(cd) || IsTaskPayloadVariable(cd) || IsHitAttributeVariable(cd) || IsCallableDataVariable(cd) || IsIncomingCallableDataVariable(cd) || IsHitObjectAttributeVariable(cd);
}

// the ones that are inputs of the shader, they are not initialized
IsNotedInputVariable :: (cd: *Code_Declaration) -> bool {
   return IsIncomingPayloadVariable(cd) || IsHitAttributeVariable(cd) || IsIncomingCallableDataVariable(cd);
}

// a noted variable is a global variable of the module: it is written in "Types, variables and constants" and the entry point lists it.
// returns false if the variable has no note. a local one is declared where its declaration is generated, a global one where it is used first.
DeclareNotedVariable :: (data: *CompilationData, cd: *Code_Declaration, variableIdentifier: Identifier) -> bool {
   InStages :: (stages: ShaderStages, caller := #scope_caller) -> bool #expand {
      data := caller.data;
      return ((cast(u32) stages) & (cast(u32) 1 << cast(u32) data.shaderType)) != 0;
   }

   if (IsPayloadVariable(cd)) {
      assert(InStages(.Rgen | .Rchit | .Rmiss), "a @% variable only exists in rgen, rchit and rmiss shaders. loc: %", RAY_PAYLOAD_QUALIFIER, GetLocationString(cd));
      array_add(*data.rayPayloadVariableIdentifiers, variableIdentifier);
   } else if (IsIncomingPayloadVariable(cd)) {
      assert(InStages(.Rchit | .Rmiss | .Rahit), "a @% variable only exists in rchit, rmiss and rahit shaders. loc: %", INCOMING_RAY_PAYLOAD_QUALIFIER, GetLocationString(cd));
      assert(data.incomingRayPayloadVariableIdentifier.type == .Invalid, "only one % variable is allowed. loc: %", INCOMING_RAY_PAYLOAD_QUALIFIER, GetLocationString(cd));
      data.incomingRayPayloadVariableIdentifier = variableIdentifier;
   } else if (IsWorkgroupVariable(cd)) {
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else if (IsTaskPayloadVariable(cd)) {
      assert(InStages(.Task | .Mesh), "a @% variable only exists in task and mesh shaders. loc: %", TASK_PAYLOAD_QUALIFIER, GetLocationString(cd));
      assert(data.taskPayloadVariableIdentifier.type == .Invalid, "only one @% variable is allowed. loc: %", TASK_PAYLOAD_QUALIFIER, GetLocationString(cd));
      data.taskPayloadVariableIdentifier = variableIdentifier;
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else if (IsHitAttributeVariable(cd)) {
      assert(InStages(.Rchit | .Rahit | .Rint), "a @% variable only exists in rchit, rahit and rint shaders. loc: %", HIT_ATTRIBUTE_QUALIFIER, GetLocationString(cd));
      assert(!data.hitAttributeDeclared, "only one @% variable is allowed. loc: %", HIT_ATTRIBUTE_QUALIFIER, GetLocationString(cd));
      data.hitAttributeDeclared = true;
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else if (IsCallableDataVariable(cd)) {
      assert(InStages(.Rgen | .Rchit | .Rmiss | .Rcall), "a @% variable only exists in rgen, rchit, rmiss and rcall shaders. loc: %", CALLABLE_DATA_QUALIFIER, GetLocationString(cd));
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else if (IsIncomingCallableDataVariable(cd)) {
      assert(InStages(.Rcall), "a @% variable only exists in rcall shaders. loc: %", INCOMING_CALLABLE_DATA_QUALIFIER, GetLocationString(cd));
      assert(!data.incomingCallableDataDeclared, "only one @% variable is allowed. loc: %", INCOMING_CALLABLE_DATA_QUALIFIER, GetLocationString(cd));
      data.incomingCallableDataDeclared = true;
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else if (IsHitObjectAttributeVariable(cd)) {
      assert(InStages(.Rgen | .Rchit | .Rmiss), "a @% variable only exists in rgen, rchit and rmiss shaders. loc: %", HIT_OBJECT_ATTRIBUTE_QUALIFIER, GetLocationString(cd));
      array_add(*data.interfaceVariableIdentifiers, variableIdentifier);
   } else {
      return false;
   }

   TableAdd(*data.declaredVariables, cd, .{});
   return true;
}

// EmitMeshTasks, IgnoreIntersection and TerminateRay are not like return, they end the invocation like abort() from any function.
// the defers that are pending at that point cant run: the ones of the current function could be generated, but the ones of the functions above it cant.
// so all of them are errors. a defer that has already run (it is out of scope, or the function it is in has returned) is fine.
// the terminator itself can be in a deferred block, the defers that have run are not in deferStack then (see GenerateDefers).
NoteInvocationEnd :: (data: *CompilationData, name: string, node: *Code_Node, currentFunction: *Code_Procedure_Header) {
   if (!data.isBlockReachable) return;

   if (data.deferStack.count > 0) {
      assert(false, "% ends the invocation from any function, the pending defer wouldnt run. end the scope of the defer before it. defer: %, loc: %", name, GetLocationString(data.deferStack[data.deferStack.count - 1]), GetLocationString(node));
   }

   data.endsInvocation = true;
   array_add_if_unique(*data.invocationEndingFunctions, currentFunction);
}

// a call that is made while a defer is pending. it is checked after all the functions are generated, the callee might not have been generated yet.
CallWithPendingDefer :: struct {
   callee:  *Code_Procedure_Header;
   call:    *Code_Node;
   defer_:  *Code_Defer;
}

AssertCallsCantSkipDefers :: (data: *CompilationData) {
   visited: Table(*Code_Procedure_Header, bool);
   defer deinit(*visited);

   for data.callsWithPendingDefers {
      if (CanEndInvocation(data, it.callee, *visited)) {
         assert(false, "% can end the invocation (with %, % or %, maybe in a function it calls), the pending defer wouldnt run. end the scope of the defer before the call. defer: %, loc: %", it.callee.name, EMIT_MESH_TASKS_NAME, IGNORE_INTERSECTION_FUNCTION_NAME, TERMINATE_RAY_FUNCTION_NAME, GetLocationString(it.defer_), GetLocationString(it.call));
      }
   }
}

// visited is only the functions that cant, it can be shared between the calls.
CanEndInvocation :: (data: *CompilationData, function: *Code_Procedure_Header, visited: *Table(*Code_Procedure_Header, bool)) -> bool {
   if (array_find(data.invocationEndingFunctions, function)) return true;
   if (table_contains(visited, function)) return false;
   table_add(visited, function, true);

   found, dependencies := table_find(*functionDependencyTable, function);
   assert(found, "function: %", function.name);
   for dependencies {
      if (CanEndInvocation(data, it, visited)) return true;
   }

   return false;
}

// the task payload is read only in mesh shaders. spirv-val doesnt check this.
// the memory semantics operand of an atomic. an ordering orders buffer, workgroup and image memory, like the semantics of SubgroupBarrier
SpirvMemorySemantics :: (semantics: MemorySemantics) -> SpvMemorySemanticsMask {
   MEMORY :: SpvMemorySemanticsMask.UniformMemoryMask | .WorkgroupMemoryMask | .ImageMemoryMask;
   if semantics == {
      case .Relaxed;        return .MaskNone;
      case .Acquire;        return .AcquireMask | MEMORY;
      case .Release;        return .ReleaseMask | MEMORY;
      case .AcquireRelease; return .AcquireReleaseMask | MEMORY;
   }
   assert(false, "semantics: %", semantics);
   return .MaskNone;
}

AssertWritable :: (data: *CompilationData, pointerType: *TypeInfoPointer, node: *Code_Node) {
   assert(data.shaderType != .Mesh || pointerType.storageClass != .TaskPayloadWorkgroupEXT, "a @% variable is read only in mesh shaders. loc: %", TASK_PAYLOAD_QUALIFIER, GetLocationString(node));
}

// the capabilities and extensions that are declared only if something that needs them is used
RequireCapability :: (data: *CompilationData, capability: SpvCapability) {
   array_add_if_unique(*data.capabilities, capability);
}

RequireExtension :: (data: *CompilationData, extension: string) {
   array_add_if_unique(*data.extensions, extension);
}

RequireRayQuery :: (data: *CompilationData) {
   RequireCapability(data, .RayQueryKHR);
   RequireExtension(data, "SPV_KHR_ray_query");
}

// the variables this module declares: the members of spirvIntrinsics (images, meshvertices, the builtins...) and the push data variables, see RegisterIntrinsicVariable
IsModuleGlobalVariable :: (cd: *Code_Declaration) -> bool {
   if (cd == meshVerticesVariableIdentifier.variable.declaration)                return true;
   if (cd == meshPrimitivesVariableIdentifier.variable.declaration)              return true;
   if (cd == imageHeapVariableIdentifier.variable.declaration)                   return true;
   if (cd == samplerHeapVariableIdentifier.variable.declaration)                 return true;
   if (cd == meshPipelinePushDataVariableIdentifier.variable.declaration)        return true;
   if (cd == rtxPipelinePushDataVariableIdentifier.variable.declaration)         return true;
   if (cd == computePipelinePushDataVariableIdentifier.variable.declaration)     return true;
   for meshPrimitiveIndicesIdentifiers  if (cd == it.variable.declaration) return true;
   for builtinVariableIdentifiers       if (cd == it.variable.declaration) return true;
   return false;
}

GetNodeType :: (node: *Code_Node, caller := #scope_caller) -> *Type_Info #expand {
   // the data of the caller is a pointer, except in CompileToSpirv where it is the CompilationData itself
   #if type_of(caller.data) == CompilationData  data := *caller.data;
   else                                         data := caller.data;
   found, type := table_find(*data.codeNodeTypes, node);
   // the arguments of assert are evaluated even if it doesnt fail, the location is only formatted if it is needed
   if (!found)  assert(false, "the node has no type. loc: %", GetLocationString(node));

   return type;
}

Signedness :: enum {
   Unsigned;
   Signed;
}

//
// following functions would be trivial if vectors were not to be structs. thats so dumb but i dont have anything better. kayu
//       - apila, 06/06/26
//

// index into MESH_PRIMITIVE_INDICES, -1 if the variable is not one of them
GetMeshPrimitiveIndicesIndex :: (variable: Identifier) -> int {
   for meshPrimitiveIndicesIdentifiers  if (IdentifierCompare(it, variable)) return it_index;
   return -1;
}

// index into BUILTIN_VARIABLES, -1 if the variable is not one of them
GetBuiltinVariableIndex :: (variable: Identifier) -> int {
   for builtinVariableIdentifiers  if (IdentifierCompare(it, variable)) return it_index;
   return -1;
}

IsBuiltinVariableAvailable :: (builtin: BuiltinVariable, shaderType: ShaderType) -> bool {
   return ((cast(u32) builtin.stages) & (cast(u32) 1 << cast(u32) shaderType)) != 0;
}

// the builtin variables this shader uses. (GetSSAId was called on them while generating the instructions)
GetUsedBuiltinVariables :: (data: *CompilationData) -> [..] int {
   result: [..] int;
   result.allocator = temp;
   for builtinVariableIdentifiers {
      if (table_contains(*data.identifierToSSAId, it)) array_add(*result, it_index);
   }
   return result;
}

IsMatrixType :: (type: *Type_Info) -> bool {
   return CompareType(type, type_info(mat2)) || CompareType(type, type_info(mat3)) || CompareType(type, type_info(mat4)) || CompareType(type, type_info(f32x3x4));
}

GetMatrixVector :: (type: *Type_Info) -> *Type_Info {
   // matrices are defined as array of arrays.
   assert(type.type == .VARIANT);
   ti := UnwindVariantsAllTheWay(type);
   assert(ti.type == .ARRAY && ti.(*Type_Info_Array).array_type == .FIXED);
   tia := ti.(*Type_Info_Array);
   return tia.element_type;
}

GetVectorSize :: (type: *Type_Info) -> int {
   assert(type.type == .STRUCT);
   tis := cast(*Type_Info_Struct) type;
   return tis.runtime_size;
}

GetVectorComponentCount :: (type: *Type_Info) -> int {
   assert(type.type == .STRUCT);
   tis := cast(*Type_Info_Struct) type;
   return GetStructMembers(tis).count;
}

GetScalarTypeOrVectorElementType :: (type_: *Type_Info) -> *Type_Info {
   type := UnwindEnum(type_);
   if type.type == {
      case .INTEGER; #through;
      case .FLOAT;
         return type;
      case .STRUCT;
         tis := cast(*Type_Info_Struct) type;
         return tis.members[0].type;
      case; assert(false); return null;
   }
}

IsFloatScalarOrVector :: (type_: *Type_Info) -> bool {
   type := UnwindVariantsUpToDistinct(type_);
   if (type.type == .FLOAT) {
      return true;
   } else if (type.type == .STRUCT) {
      tis := cast(*Type_Info_Struct) type;
      member := tis.members[0].type;
      return member.type == .FLOAT;
   } else {
      return false;
   }
}

IsIntScalarOrVector :: (type_: *Type_Info) -> bool {
   type := UnwindEnum(type_);
   if (type.type == .INTEGER) {
      return true;
   } else if (type.type == .STRUCT) {
      tis := cast(*Type_Info_Struct) type;
      member := tis.members[0].type;
      return member.type == .INTEGER;
   } else {
      return false;
   }
}

GetScalarOrVectorIntSignedness :: (type_: *Type_Info) -> Signedness {
   type := UnwindEnum(type_);
   if (type.type == .INTEGER) {
      tii := cast(*Type_Info_Integer) type;
      return ifx tii.signed then .Signed else .Unsigned;
   } else {
      // this assertion is because this is currently how i implemented vectors
      assert(type.type == .STRUCT, "type: %", type.*);
      tis := cast(*Type_Info_Struct) type;
      member := tis.members[0].type;

      assert(member.type == .INTEGER);
      tiiMember := cast(*Type_Info_Integer) member;
      return ifx tiiMember.signed then .Signed else .Unsigned;
   }
}

//
// since vectors are structs (see the comment in DoCast) checking whether a type is one of the builtin scalars or vectors
// used to be a long chain of CompareType calls. these describe every builtin scalar and vector so it can be done with a single lookup.
//
NumericKind :: enum u8 {
   Bool;
   Signed;
   Unsigned;
   Float;
}

NumericInfo :: struct {
   kind:       NumericKind;
   bitSize:    int; // of a single component. 0 for bool since spirv bool has no bit size.
   components: int; // 1 for scalars.
}

NumericTypeEntry :: struct {
   type: Type;
   using info: NumericInfo;
}

NUMERIC_TYPES :: NumericTypeEntry.[
   .{ bool,  .{ .Bool,     0,  1 } },
   .{ bool2, .{ .Bool,     0,  2 } },
   .{ bool3, .{ .Bool,     0,  3 } },
   .{ bool4, .{ .Bool,     0,  4 } },
   .{ u8,    .{ .Unsigned, 8,  1 } },
   .{ u8x2,  .{ .Unsigned, 8,  2 } },
   .{ u8x3,  .{ .Unsigned, 8,  3 } },
   .{ u8x4,  .{ .Unsigned, 8,  4 } },
   .{ s8,    .{ .Signed,   8,  1 } },
   .{ s8x2,  .{ .Signed,   8,  2 } },
   .{ s8x3,  .{ .Signed,   8,  3 } },
   .{ s8x4,  .{ .Signed,   8,  4 } },
   .{ s16,   .{ .Signed,   16, 1 } },
   .{ s16x2, .{ .Signed,   16, 2 } },
   .{ s16x3, .{ .Signed,   16, 3 } },
   .{ s16x4, .{ .Signed,   16, 4 } },
   .{ u16,   .{ .Unsigned, 16, 1 } },
   .{ u16x2, .{ .Unsigned, 16, 2 } },
   .{ u16x3, .{ .Unsigned, 16, 3 } },
   .{ u16x4, .{ .Unsigned, 16, 4 } },
   .{ s32,   .{ .Signed,   32, 1 } },
   .{ s32x2, .{ .Signed,   32, 2 } },
   .{ s32x3, .{ .Signed,   32, 3 } },
   .{ s32x4, .{ .Signed,   32, 4 } },
   .{ u32,   .{ .Unsigned, 32, 1 } },
   .{ u32x2, .{ .Unsigned, 32, 2 } },
   .{ u32x3, .{ .Unsigned, 32, 3 } },
   .{ u32x4, .{ .Unsigned, 32, 4 } },
   .{ s64,   .{ .Signed,   64, 1 } },
   .{ s64x2, .{ .Signed,   64, 2 } },
   .{ s64x3, .{ .Signed,   64, 3 } },
   .{ s64x4, .{ .Signed,   64, 4 } },
   .{ u64,   .{ .Unsigned, 64, 1 } },
   .{ u64x2, .{ .Unsigned, 64, 2 } },
   .{ u64x3, .{ .Unsigned, 64, 3 } },
   .{ u64x4, .{ .Unsigned, 64, 4 } },
   .{ f32,   .{ .Float,    32, 1 } },
   .{ f32x2, .{ .Float,    32, 2 } },
   .{ f32x3, .{ .Float,    32, 3 } },
   .{ f32x4, .{ .Float,    32, 4 } },
   .{ f64,   .{ .Float,    64, 1 } },
   .{ f64x2, .{ .Float,    64, 2 } },
   .{ f64x3, .{ .Float,    64, 3 } },
   .{ f64x4, .{ .Float,    64, 4 } },
];

// returns false if type is not a builtin scalar or vector
GetNumericInfo :: (type: *Type_Info) -> NumericInfo, bool {
   for NUMERIC_TYPES {
      if (CompareType(type, cast(*Type_Info) it.type)) return it.info, true;
   }

   return .{}, false;
}

// returns null if there is no builtin scalar or vector with that shape. (for example there is no s8 or f64)
GetNumericType :: (kind: NumericKind, bitSize: int, components: int) -> *Type_Info {
   for NUMERIC_TYPES {
      if (it.kind == kind && it.bitSize == bitSize && it.components == components) return cast(*Type_Info) it.type;
   }

   return null;
}

GetNumericType :: (info: NumericInfo) -> *Type_Info {
   return GetNumericType(info.kind, info.bitSize, info.components);
}

IsNumericVector :: (type: *Type_Info) -> bool {
   info, ok := GetNumericInfo(type);
   return ok && info.components > 1;
}

// this code (and other codes) would have been a lot cleaner if i were to have proper vector types.
//
// "spirvType" is always castTo. better remove it      - apila, 06/06/26
DoCast :: (data: *CompilationData, b: *BuilderType, castTo: *Type_Info, castFrom: *Type_Info, expressionSSAId: SSAId, node: *Code_Node, spirvType: **Type_Info = null) -> SSAId {
   castToIdentifier: Identifier = .{ type = ._Type, _type = castTo };
   castFromIdentifier: Identifier = .{ type = ._Type, _type = castFrom };

   if (spirvType != null) spirvType.* = castTo;

   // to bool: x != 0, or for pointers x != null. jai also inserts this cast for conditions that are not bool (if flags & .X { })
   castToInfo, castToIsNumeric := GetNumericInfo(castTo);
   if (castToIsNumeric && castToInfo.kind == .Bool) {
      castFromInfo, castFromIsNumeric := GetNumericInfo(castFrom);
      if (castFromIsNumeric && castFromInfo.kind == .Bool) return expressionSSAId;

      resultSSAId := GetNextSSAId(data);

      if (castFrom.type == TYPE_INFO_POINTER_TAG) {
         u64Type := cast(*Type_Info) u64;
         addressSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ConvertPtrToU, GetSSAId(data, .{ type = ._Type, _type = u64Type }), addressSSAId, expressionSSAId);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .INotEqual, GetSSAId(data, castToIdentifier), resultSSAId, addressSSAId, GetSSAId(data, .{ type = .NullConstant, nullConstant = u64Type }));
         return resultSSAId;
      }

      assert(castFromIsNumeric && castFromInfo.components == castToInfo.components, "cant cast % to %. loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));

      op := ifx castFromInfo.kind == .Float then SpvOp.FUnordNotEqual else SpvOp.INotEqual;
      zeroSSAId := GetSSAId(data, .{ type = .NullConstant, nullConstant = castFrom });
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, op, GetSSAId(data, castToIdentifier), resultSSAId, expressionSSAId, zeroSSAId);
      return resultSSAId;
   }

   // from bool: ifx x then 1 else 0
   castFromInfo, castFromIsNumeric := GetNumericInfo(castFrom);
   if (castFromIsNumeric && castFromInfo.kind == .Bool) {
      assert(castToIsNumeric && castToInfo.components == 1 && castFromInfo.components == 1, "cant cast % to %. loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));

      one: Identifier;
      if (castToInfo.kind == .Float) {
         one = FloatLiteralIdentifier(1, castToInfo.bitSize);
      } else {
         one = .{ type = .IntLiteral, intLiteral = .{ unsigned = castToInfo.kind == .Unsigned, value._s64 = 1, bitSize = castToInfo.bitSize } };
      }

      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Select, GetSSAId(data, castToIdentifier), resultSSAId, expressionSSAId, GetSSAId(data, one), GetSSAId(data, .{ type = .NullConstant, nullConstant = castTo }));
      return resultSSAId;
   }

   bothPointer := castTo.type == TYPE_INFO_POINTER_TAG && castFrom.type == TYPE_INFO_POINTER_TAG;
   if (bothPointer) {
      fromStorageClass := (cast(*TypeInfoPointer) castFrom).storageClass;
      toStorageClass := (cast(*TypeInfoPointer) castTo).storageClass;
      assert(fromStorageClass == toStorageClass, "a pointer to % memory cant be a pointer to % memory (for example a pointer to a local variable cant be passed to a procedure, stored or chosen with ifx). loc: %", fromStorageClass, toStorageClass, GetLocationString(node));
      assert(fromStorageClass == .PhysicalStorageBuffer, "a pointer to % memory cant be cast to a pointer to another type (% to %), only a pointer to buffer memory. loc: %", fromStorageClass, TypeName(castFrom), TypeName(castTo), GetLocationString(node));

      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(
         b,
         *data.isBlockReachable,
         .Bitcast,
         GetSSAId(data, castToIdentifier),
         resultSSAId,
         expressionSSAId
      );

      return resultSSAId;
   }

   assert(castFrom.type != TYPE_INFO_POINTER_TAG, "a cast of a pointer to % is not supported, a pointer can only be cast to another pointer or to bool. loc: %", TypeName(castTo), GetLocationString(node));
   assert(castTo.type != TYPE_INFO_POINTER_TAG, "a cast of % to a pointer is not supported, only a pointer can be cast to a pointer. loc: %", TypeName(castFrom), GetLocationString(node));

   AssertNotDistinctType(castTo, node);
   AssertNotDistinctType(castFrom, node);

   // then neither pointer
   assert(castTo.type != TYPE_INFO_POINTER_TAG && castFrom.type != TYPE_INFO_POINTER_TAG, "castTo: %, castFrom: %, loc: %", TypeName(castTo), TypeName(castFrom), GetLocationString(node));

   // doing vector or scalar cast for integers (floats not yet implemented)
   // this is a two stage cast:
   //    1. size extend or truncate
   //    2. signedness
   // you have to use OpBitcast for the second stage, and OpXConvert for the first one.
   //
   // sizeCastType = .{ size = castTo.size, signedness = castFrom.signedness };
   //
   // if i had Type_Info_Vector, it would be easy. or if i were to declare the vectors as:
   //    s32x3 :: #type,distinct [3] s32;
   // rather than
   //    s32x3 :: struct { x: s32; y: s32; z: s32; };
   //
   // then it would have been a lot easier, but as you know defining vectors as arrays has its own downsides, so idk man.
   //       - apila, 06/06/26

   fromInfo, fromIsNumeric := GetNumericInfo(castFrom);

   if (fromIsNumeric && fromInfo.kind == .Float) {
      toInfo, toIsNumeric := GetNumericInfo(castTo);

      // float to float (f32 and f64)
      if (toIsNumeric && toInfo.kind == .Float) {
         assert(toInfo.components == fromInfo.components, "castFrom: %, castTo: %, loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));
         if (toInfo.bitSize == fromInfo.bitSize) return expressionSSAId;

         resultSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .FConvert, GetSSAId(data, .{ type = ._Type, _type = castTo }), resultSSAId, expressionSSAId);
         return resultSSAId;
      }

      // float to int
      assert(toIsNumeric && (toInfo.kind == .Signed || toInfo.kind == .Unsigned), "not yet implemented! castFrom: %, castTo: %, loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));
      assert(toInfo.components == fromInfo.components, "castFrom: %, castTo: %, loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));

      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(
         b,
         *data.isBlockReachable,
         ifx toInfo.kind == .Signed then SpvOp.ConvertFToS else SpvOp.ConvertFToU,
         GetSSAId(data, .{ type = ._Type, _type = castTo }),
         resultSSAId,
         expressionSSAId
      );

      return resultSSAId;
   }

   fromIsInt := fromIsNumeric && (fromInfo.kind == .Signed || fromInfo.kind == .Unsigned);
   assert(fromIsInt, "not yet implemented! castFrom: %, loc: %", TypeName(castFrom), GetLocationString(node));

   if (IsIntScalarOrVector(castTo)) {
      // int to int
      toInfo, toIsNumeric := GetNumericInfo(castTo);
      assert(toIsNumeric, "not yet implemented! castTo: %, loc: %", TypeName(castTo), GetLocationString(node));

      sizeCastType := GetNumericType(fromInfo.kind, toInfo.bitSize, toInfo.components);
      assert(sizeCastType != null, "not yet implemented!");

      sizeCastSSAId: SSAId;
      if (!CompareType(castFrom, sizeCastType)) {
         sizeCastSSAId = GetNextSSAId(data);
         WriteSingleInstructionIfReachable(
            b,
            *data.isBlockReachable,
            ifx fromInfo.kind == .Signed then SpvOp.SConvert else SpvOp.UConvert,
            GetSSAId(data, .{ type = ._Type, _type = sizeCastType }),
            sizeCastSSAId,
            expressionSSAId
         );
      } else {
         sizeCastSSAId = expressionSSAId;
      }

      resultSSAId: SSAId;
      if (toInfo.kind != fromInfo.kind) {
         resultSSAId = GetNextSSAId(data);
         WriteSingleInstructionIfReachable(
            b,
            *data.isBlockReachable,
            .Bitcast,
            GetSSAId(data, .{ type = ._Type, _type = castTo }),
            resultSSAId,
            sizeCastSSAId
         );
      } else {
         resultSSAId = sizeCastSSAId;
      }

      return resultSSAId;
   } else {
      // int to float
      assert(IsFloatScalarOrVector(castTo), "a cast from % to % is not supported. loc: %", TypeName(castFrom), TypeName(castTo), GetLocationString(node));

      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(
         b,
         *data.isBlockReachable,
         ifx fromInfo.kind == .Signed then SpvOp.ConvertSToF else SpvOp.ConvertUToF,
         GetSSAId(data, .{ type = ._Type, _type = castTo }),
         resultSSAId,
         expressionSSAId
      );

      return resultSSAId;
   }
}

//
// the operators on the builtin scalars, vectors and matrices are generated from the operator itself (the operator procedures declared for vectors only exist so that jai typechecks).
// an operator on any other type is an operator procedure the user declared, but the compiler doesnt tell the metaprogram which procedure it chose for the operator
// (Code_Binary_Operator doesnt have it), and choosing it here would mean doing the overload resolution of jai.
//
// a distinct type can be declared, loaded and stored. there is no way to compute with it.
AssertNotDistinctType :: (type: *Type_Info, node: *Code_Node) {
   if (IsMatrixType(type)) return;
   assert(UnwindVariantsUpToDistinct(type).type != .VARIANT, "% is a distinct type, literals, casts and operators of distinct types are not supported. use #type,isa or the type itself. loc: %", TypeName(type), GetLocationString(node));
}

AssertNotUserOperator :: (leftType: *Type_Info, rightType: *Type_Info, node: *Code_Binary_Operator) {
   IsBuiltin :: (type: *Type_Info) -> bool {
      _, isNumeric := GetNumericInfo(type);
      return isNumeric || IsMatrixType(type) || type.type == TYPE_INFO_POINTER_TAG;
   }

   assert(IsBuiltin(leftType) && IsBuiltin(rightType), "operator % on % and % is an operator procedure. they are not supported because the jai compiler doesnt tell the metaprogram which operator procedure is called. call a procedure instead. loc: %", OperatorToString(node.operator_type), TypeName(leftType), TypeName(rightType), GetLocationString(node));
}

// the compiler passes the object a for loop iterates to for_expansion as cast(T) *object (if the parameter is not a pointer).
// that is the object itself. taking the address is not possible if the object is a local variable.
IsCastOfAddressToPointee :: (cc: *Code_Cast) -> bool {
   if (cc.expression.kind != .UNARY_OPERATOR) return false;
   cuo := cast(*Code_Unary_Operator) cc.expression;
   if (cuo.operator_type != #char "*" || cuo.subexpression.type == null) return false;

   // a pointer can be cast to these, so it is a cast the user wrote: cast(u64) *x is the address of x, cast(bool) *x is true
   type := UnwindEnum(UnwindVariantsAllTheWay(cc.type));
   if (type.type == .POINTER || type.type == .INTEGER || type.type == .BOOL) return false;
   return cc.type == cuo.subexpression.type;
}

// for error messages
TypeName :: (type: *Type_Info) -> string {
   if type.type == {
      case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;  return (cast(*TypeInfoDecorationlessCopyOfStruct) type).copyOf.name;
      case TYPE_INFO_POINTER_TAG;                        return tprint("*% (%)", TypeName((cast(*TypeInfoPointer) type).pointerTo), (cast(*TypeInfoPointer) type).storageClass);
      case TYPE_INFO_RUNTIME_ARRAY_TAG;                  return tprint("[] %", TypeName((cast(*TypeInfoRuntimeArray) type).elementType));
      case TYPE_INFO_IMAGE_TAG;                          return "image";
      case TYPE_INFO_SAMPLED_IMAGE_TAG;                  return "sampled image";
      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         if (tia.array_type == .FIXED) return tprint("[%] %", tia.array_count, TypeName(tia.element_type));
         return tprint("[] %", TypeName(tia.element_type));

      case .VARIANT;
         return (cast(*Type_Info_Variant) type).name;

      case .STRUCT;
         return (cast(*Type_Info_Struct) type).name;

      case .INTEGER;
         tii := cast(*Type_Info_Integer) type;
         return tprint("%1%2", ifx tii.signed then "s" else "u", tii.runtime_size * 8);

      case .FLOAT;    return tprint("f%", type.runtime_size * 8);
      case .BOOL;     return "bool";
      case .VOID;     return "void";
      case .ENUM;     return (cast(*Type_Info_Enum) type).name;
      case .POINTER;  return tprint("*%", TypeName((cast(*Type_Info_Pointer) type).pointer_to));
   }

   return tprint("%", type.type);
}

OperatorToString :: (operatorType: Operator_Type) -> string {
   if (cast(int) operatorType < 128) return tprint("%", string.{ 1, cast(*u8) *operatorType });
   return tprint("%", operatorType);
}

// converts a value to the type it should be (implicit conversions of jai, or between a struct and its decorationless copy)
ConvertValue :: (data: *CompilationData, b: *BuilderType, ssaId: SSAId, fromType: *Type_Info, toType: *Type_Info, node: *Code_Node) -> SSAId {
   if (CompareType(fromType, toType)) return ssaId;

   // a fixed array is viewed by GenerateArrayViewOfFixedArray, it is converted here when jai doesnt cast it: a mesh output is an array view in jai but a fixed array in spirv
   assert(!IsArrayOfType(toType, .VIEW) || !IsArrayOfType(fromType, .FIXED), "an array view can only point to an array in a buffer, not to a mesh output, a workgroup array, a local array or a constant. a mesh output can be given to a [] parameter of a procedure or a macro (see BindArrayArguments). loc: %", GetLocationString(node));

   // a struct (or array) and its decorationless copy are logically the same type, OpCopyLogical converts between them in both directions.
   if (IsDecorationlessType(toType) || IsDecorationlessType(fromType)) {
      assert(CompareType(GetDecoratedType(toType), GetDecoratedType(fromType)), "a % cant be converted to a %. loc: %", TypeName(GetDecoratedType(fromType)), TypeName(GetDecoratedType(toType)), GetLocationString(node));
      resultSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .CopyLogical, GetSSAId(data, .{ type = ._Type, _type = toType }), resultSSAId, ssaId);
      return resultSSAId;
   }

   isAsPointer, memberPointerSSAId := ConvertPointerToAsMember(data, b, ssaId, fromType, toType, node);
   if (isAsPointer) return memberPointerSSAId;

   return DoCast(data, b, toType, fromType, ssaId, node);
}

// the type of the amount has nothing to do with the type of the value in these
IsShiftOrRotate :: (type: Operator_Type) -> bool {
   return type == .SHIFT_LEFT || type == .SHIFT_RIGHT || type == .ROTATE_LEFT || type == .ROTATE_RIGHT;
}

// *, +, -, /, %
// any binary operator that has this spirv signature:
//    <id>          <id>      <id>        <id>
//  Result Type    Result   Operand 1   Operand 2
DoBinaryArithmetic :: (data: *CompilationData, b: *BuilderType, leftType: *Type_Info, leftId: SSAId, rightType: *Type_Info, rightId: SSAId, operatorType: Operator_Type, node: *Code_Node, spirvType: **Type_Info = null) -> SSAId {
   // broadcasting. spirv has no instructions that take a vector and a scalar (except OpVectorTimesScalar), so the scalar is made into a vector:
   //    v + s   ->   v + .{ s, s, s }
   // the scalar must already be of the component type of the vector, see GetArithmeticOperandTypes.
   if (!IsShiftOrRotate(operatorType)) {
      leftInfo, leftIsNumeric := GetNumericInfo(leftType);
      rightInfo, rightIsNumeric := GetNumericInfo(rightType);

      if (leftIsNumeric && rightIsNumeric && leftInfo.components != rightInfo.components && (leftInfo.components == 1 || rightInfo.components == 1)) {
         scalarIsLeft := leftInfo.components == 1;
         vectorType := ifx scalarIsLeft then rightType else leftType;
         vectorInfo := ifx scalarIsLeft then rightInfo else leftInfo;
         scalarInfo := ifx scalarIsLeft then leftInfo else rightInfo;
         vectorId := ifx scalarIsLeft then rightId else leftId;
         scalarId := ifx scalarIsLeft then leftId else rightId;

         assert(scalarInfo.kind == vectorInfo.kind && scalarInfo.bitSize == vectorInfo.bitSize, "can only broadcast a scalar of the component type of the vector. left: %, right: %, loc: %", leftType.*, rightType.*, GetLocationString(node));

         if (spirvType != null) spirvType.* = vectorType;

         // multiplication is commutative so the order doesnt matter
         if (vectorInfo.kind == .Float && operatorType == #char "*") {
            resultSSAId := GetNextSSAId(data);
            WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .VectorTimesScalar, GetSSAId(data, .{ type = ._Type, _type = vectorType }), resultSSAId, vectorId, scalarId);
            return resultSSAId;
         }

         broadcastSSAId := GetNextSSAId(data);
         operands: [..] Any;
         operands.allocator = temp;
         array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = vectorType }));
         array_add(*operands, broadcastSSAId);
         for 1..vectorInfo.components  array_add(*operands, scalarId);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .CompositeConstruct, .. operands);

         if (scalarIsLeft) {
            return DoBinaryArithmetic(data, b, vectorType, broadcastSSAId, vectorType, vectorId, operatorType, node, spirvType);
         } else {
            return DoBinaryArithmetic(data, b, vectorType, vectorId, vectorType, broadcastSSAId, operatorType, node, spirvType);
         }
      }
   }

   //
   // spirv has no rotate. like jai, the bits are rotated (the sign too) and the amount wraps around the bit size: x <<< -1 is x >>> 1.
   //    x <<< n   ->   (x << (n & (size - 1))) | (x >>,logical (-n & (size - 1)))
   // both amounts are smaller than the size, so the shifts are always defined. if n is 0 both are x.
   //
   if (operatorType == .ROTATE_LEFT || operatorType == .ROTATE_RIGHT) {
      leftInfo, leftIsNumeric := GetNumericInfo(leftType);
      rightInfo, rightIsNumeric := GetNumericInfo(rightType);
      assert(leftIsNumeric  && leftInfo.components  == 1 && (leftInfo.kind  == .Signed || leftInfo.kind  == .Unsigned), "can only rotate integers. type: %, loc: %", TypeName(leftType), GetLocationString(node));
      assert(rightIsNumeric && rightInfo.components == 1 && (rightInfo.kind == .Signed || rightInfo.kind == .Unsigned), "rotate amount must be an integer. type: %, loc: %", TypeName(rightType), GetLocationString(node));

      if (spirvType != null) spirvType.* = leftType;

      maskSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = rightInfo.kind == .Unsigned, value._s64 = leftInfo.bitSize - 1, bitSize = rightInfo.bitSize } });
      amountSSAId := EmitValue(data, b, .BitwiseAnd, rightType, rightId, maskSSAId);
      oppositeSSAId := EmitValue(data, b, .BitwiseAnd, rightType, EmitValue(data, b, .SNegate, rightType, rightId), maskSSAId);
      if (operatorType == .ROTATE_RIGHT) amountSSAId, oppositeSSAId = oppositeSSAId, amountSSAId;

      highSSAId := EmitValue(data, b, .ShiftLeftLogical, leftType, leftId, amountSSAId);
      lowSSAId := EmitValue(data, b, .ShiftRightLogical, leftType, leftId, oppositeSSAId);
      return EmitValue(data, b, .BitwiseOr, leftType, highSSAId, lowSSAId);
   }

   resultSSAId := GetNextSSAId(data);

   // jai doesnt convert the shift amount to the type of the shifted value (in "x << 2" the 2 is s64), and spirv doesnt require it either.
   // the result has the type of the shifted value.
   if (operatorType == .SHIFT_LEFT || operatorType == .SHIFT_RIGHT) {
      leftInfo, leftIsNumeric := GetNumericInfo(leftType);
      rightInfo, rightIsNumeric := GetNumericInfo(rightType);
      assert(leftIsNumeric  && (leftInfo.kind  == .Signed || leftInfo.kind  == .Unsigned), "can only shift integers. type: %, loc: %", leftType.*, GetLocationString(node));
      assert(rightIsNumeric && (rightInfo.kind == .Signed || rightInfo.kind == .Unsigned), "shift amount must be an integer. type: %, loc: %", rightType.*, GetLocationString(node));
      assert(leftInfo.components == rightInfo.components, "shift amount must have the same number of components as the shifted value. loc: %", GetLocationString(node));

      if (spirvType != null) spirvType.* = leftType;

      //
      // like jai:
      //    x >>,logical n    is a logical shift even if x is signed
      //    a shift by the bit size of x or more (n is compared as unsigned, so a negative n too) is 0, or for >> of a signed x without ,logical it is x >> (size - 1) (all bits are the sign).
      //                      in spirv the result of such a shift is undefined, so it is selected:  ifx n < size then x << n else 0
      //    x <<,small n      says n is smaller than the size, it is not checked.
      // the shift is not checked if n is a constant that is smaller than the size.
      //
      assert(node.kind == .BINARY_OPERATOR, "loc: %", GetLocationString(node));
      cbo := cast(*Code_Binary_Operator) node;
      isLogical := (cbo.flags & .SHIFT_MARKED_AS_LOGICAL) != 0;
      isSmall := (cbo.flags & .SHIFT_MARKED_AS_SMALL) != 0;
      signedness := ifx leftInfo.kind == .Signed && !isLogical then Signedness.Signed else .Unsigned;
      leftTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = leftType });

      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, GetIntegerOpFromOperatorType(operatorType, signedness), leftTypeSSAId, resultSSAId, leftId, rightId);

      amount, amountIsConstant := EvaluateConstant(data, cbo.right);
      if (isSmall || (amountIsConstant && amount.kind == .Int && amount.bits < cast(u64) leftInfo.bitSize)) return resultSSAId;

      // the constants in the type of the amount (OpULessThan wants operands of the same width), a vector of them if it is a vector
      AmountConstant :: (value: int, caller := #scope_caller) -> SSAId #expand {
         data, rightType, rightInfo := caller.data, caller.rightType, caller.rightInfo;
         scalar: Identifier = .{ type = .IntLiteral, intLiteral = .{ unsigned = rightInfo.kind == .Unsigned, value._s64 = value, bitSize = rightInfo.bitSize } };
         return GetSSAId(data, SplatConstant(scalar, rightType, rightInfo.components));
      }

      boolType := GetNumericType(.Bool, 0, leftInfo.components);
      inRangeSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ULessThan, GetSSAId(data, .{ type = ._Type, _type = boolType }), inRangeSSAId, rightId, AmountConstant(leftInfo.bitSize));

      outOfRangeSSAId: SSAId;
      if (operatorType == .SHIFT_RIGHT && signedness == .Signed) {
         outOfRangeSSAId = GetNextSSAId(data);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ShiftRightArithmetic, leftTypeSSAId, outOfRangeSSAId, leftId, AmountConstant(leftInfo.bitSize - 1));
      } else {
         outOfRangeSSAId = GetSSAId(data, .{ type = .NullConstant, nullConstant = leftType });
      }

      selectedSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Select, leftTypeSSAId, selectedSSAId, inRangeSSAId, resultSSAId, outOfRangeSSAId);
      return selectedSSAId;
   }

   if (CompareType(rightType, leftType)) {
      type := leftType;

      if (spirvType != null) spirvType.* = type;

      typeIdentifier: Identifier = .{ type = ._Type, _type = type };
      info, isNumeric := GetNumericInfo(type);

      op: SpvOp;
      #if false {
      } else if (isNumeric && info.kind == .Float) {
         op = GetFloatOpFromOperatorType(operatorType);
      } else if (isNumeric && (info.kind == .Signed || info.kind == .Unsigned)) {
         op = GetIntegerOpFromOperatorType(operatorType, ifx info.kind == .Signed then Signedness.Signed else .Unsigned);
      } else {
         AssertNotDistinctType(type, node);
         assert(false, "operator % of % is not supported. loc: %", OperatorToString(operatorType), TypeName(type), GetLocationString(node));
      }

      // the result of OpSRem is undefined in vulkan if an operand is negative (without maintenance8), the one of OpSDiv is not.
      // a % b is a - b * (a / b)
      if (op == .SRem) {
         typeSSAId := GetSSAId(data, typeIdentifier);
         quotientSSAId := GetNextSSAId(data);
         productSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .SDiv, typeSSAId, quotientSSAId, leftId, rightId);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .IMul, typeSSAId, productSSAId, rightId, quotientSSAId);
         WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ISub, typeSSAId, resultSSAId, leftId, productSSAId);
         return resultSSAId;
      }

      WriteSingleInstructionIfReachable(
         b,
         *data.isBlockReachable,
         op,
         GetSSAId(data, typeIdentifier),
         resultSSAId,
         leftId,
         rightId
      );
   } else {
      // either need to broadcast from scalar to vector type
      // or if it is multiplication there are specific instructions for the multiplication. i should use them.

      if (operatorType == #char "*") {
         // the vector has a component for each column, the result has a component for each row (it has the type of a column).
         isLeftMatrix := IsMatrixType(leftType);
         rightInfo, isRightVector := GetNumericInfo(rightType);
         isRightVector = isRightVector && rightInfo.kind == .Float && rightInfo.components > 1;

         if (isLeftMatrix && isRightVector) {
            columns := cast(*Type_Info_Array) UnwindVariantsAllTheWay(leftType);
            assert(columns.array_count == rightInfo.components, "the vector must have a component for each column of the matrix. left: %, right: %, loc: %", leftType.*, rightType.*, GetLocationString(node));
            resultType := GetMatrixVector(leftType);

            WriteSingleInstructionIfReachable(
               b,
               *data.isBlockReachable,
               .MatrixTimesVector,
               GetSSAId(data, .{ type = ._Type, _type = resultType }),
               resultSSAId,
               leftId,
               rightId
            );

            if (spirvType != null) spirvType.* = resultType;
         } else {
            assert(false, "operator * of % and % is not supported. loc: %", TypeName(leftType), TypeName(rightType), GetLocationString(node));
         }
      } else {
         assert(false, "operator % of % and % is not supported. loc: %", OperatorToString(operatorType), TypeName(leftType), TypeName(rightType), GetLocationString(node));
      }
   }

   return resultSSAId;
}

// returns true if added, false otherwise
TableAddIfNotExists :: (table: *Table, key: table.Key_Type, value: table.Value_Type) -> bool {
   entry, newlyAdded := find_or_add(table, key);

   if (newlyAdded) {
      entry.* = value;
   }

   return newlyAdded;
}

// assertion failure if exists
TableAdd :: (table: *Table, key: table.Key_Type, value: table.Value_Type) {
   entry, newlyAdded := find_or_add(table, key);
   assert(newlyAdded);

   entry.* = value;
}

// well there is a conflicting assumption on this function which i can resolve if i had more info from the compiler.
// DetermineCodeNodeTypes assumes that it only operates on nodes that are child of the entry point function (.DECLARATION depends on this).
// yet i still need to compute the types of nodes even if they are not child of the entry point function (for example global constant varaibles like PI or some shared data between cpu and gpu DEFAULT_SAMPLER_IDX, you get the idea).
// my solution would be to allow calling this function on any node, doesnt matter where it is whether it is child of the entry point or not. but for that .DECLARATION needs more information. it needs to know the scope of the declaration
// because of the decorationless struct thingy. so idk how to solve this. if Code_Nodes were to store the parent then i could have solved this issue.
//                - apila, 08/06/26
//
// ok, no more holds the assumption that DetermineCodeNodeTypes can be called only on the child of the entry point. DetermineCodeNodeTypes can be called anywhere. if you need more context to as where the Code_Nodes are you need to collect
// those in the message loop before i even start to compile any shader entry point.
//                - apila, 09/06/26
DetermineCodeNodeTypes :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   found, value := table_find(*data.codeNodeTypes, node);
   if (found) return value;

   outerNode := compilingNode;
   compilingNode = node; // see ReportFailedAssertion
   defer compilingNode = outerNode;

   if (IsScopeAccess(node)) {
      type := DetermineCodeNodeTypes(data, SkipScopeAccess(node));
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   if node.kind == {
      case .BLOCK;
         cb := cast(*Code_Block) node;
         usingBase := data.usingStack.count;
         for cb.statements {
            DetermineCodeNodeTypes(data, it);
         }
         data.usingStack.count = usingBase;

         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;

      // using x; the members of x are in scope until the end of the block
      case .USING;
         return DetermineUsingType(data, node);

      case .LITERAL;
         return DetermineLiteralType(data, node);

      // this case only called if accessing single variable (no access chains)
      // so it must be a variable declared somewhere
      case .IDENT;
         return DetermineIdentType(data, node);

      case .BINARY_OPERATOR;
         return DetermineBinaryOperatorType(data, node);

      case .PROCEDURE_HEADER;
         return DetermineProcedureHeaderType(data, node);

      case .PROCEDURE_CALL;
         return DetermineProcedureCallType(data, node);

      case .DECLARATION;
         return DetermineDeclarationType(data, node);

      case .CAST;
         return DetermineCastType(data, node);

      case .RETURN;
         return DetermineReturnType(data, node);

      case .IF;
         return DetermineIfType(data, node);

      case .WHILE;
         return DetermineWhileType(data, node);

      case .LOOP_CONTROL; {
         clc := cast(*Code_Loop_Control) node;

         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;
      }

      case .UNARY_OPERATOR;
         return DetermineUnaryOperatorType(data, node);

      case .FOR;
         return DetermineForType(data, node);

      case .EXTRACT;
         return DetermineExtractType(data, node);

      // a, b := F();   a, b := x, y;   a, b = b, a;
      case .COMPOUND_DECLARATION; {
         ccd := cast(*Code_Compound_Declaration) node;
         source := ccd.declaration_properties.expression;
         if (source != null) DetermineCodeNodeTypes(data, source);
         for ccd.comma_separated_assignment.arguments  DetermineCodeNodeTypes(data, it.node);

         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;
      }

      case .COMMA_SEPARATED_ARGUMENTS; {
         csa := cast(*Code_Comma_Separated_Arguments) node;
         for csa.arguments  DetermineCodeNodeTypes(data, it.node);

         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;
      }

      // #scope_bind(iterators)(it, it_index) in a for_expansion. the code that uses it and it_index refers to the declarations in the macro, the binding generates nothing
      case .DIRECTIVE_BIND_SCOPE;
         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;

      case .DIRECTIVE_INSERT; {
         cdi := cast(*Code_Directive_Insert) node;
         assert(cdi.expansion != null, "the compiler didnt give the expansion of #insert. loc: %", GetLocationString(node));
         type := DetermineCodeNodeTypes(data, cdi.expansion);
         TableAdd(*data.codeNodeTypes, node, type);
         return type;
      }

      case .DEFER; {
         cd := cast(*Code_Defer) node;
         DetermineCodeNodeTypes(data, cd.block);
         TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
         return cast(*Type_Info) void;
      }

      // size_of(T). it is a constant, see EvaluateConstant
      case .TYPE_QUERY; {
         ctq := cast(*Code_Type_Query) node;
         assert(ctq.query_kind == .SIZE_OF, "% is not supported in a shader. loc: %", ctq.query_kind, GetLocationString(node));
         TableAdd(*data.codeNodeTypes, node, node.type);
         return node.type;
      }

      case .DIRECTIVE_RUN;
         assert(false, "the jai compiler doesnt give the result of #run to the metaprogram, so it cant be used in a shader. loc: %", GetLocationString(node));

      case; assert(false, "% is not supported in a shader. loc: %", DescribeNodeKind(node.kind), GetLocationString(node));
   }

   assert(false, "didnt return! kind: %", node.kind);
   return null;
}

// what the user wrote, for the nodes that are not supported
DescribeNodeKind :: (kind: Code_Node.Kind) -> string {
   if kind == {
      case .MAKE_VARARGS;                 return "a procedure with a variable number of arguments (..T)";
      case .CONTEXT;                      return "the context";
      case .PUSH_CONTEXT;                 return "push_context";
      case .ASM;                          return "#asm";
      case .EXPRESSION_QUERY;             return "type_of, is_constant and so on of an expression, where it is not a compile time constant,";
      case .DIRECTIVE_COMPILE_TIME;       return "#compile_time";
      case .DIRECTIVE_LOCATION;           return "#location";
      case .DIRECTIVE_BYTES;              return "#bytes";
      case .DIRECTIVE_CODE;               return "a value of type Code";
      case .DIRECTIVE_THIS;               return "#this";
      case .DIRECTIVE_BAKE;               return "#bake_arguments inside a shader";
      case .DIRECTIVE_CONTEXT_TYPE;       return "#Context";
      case .DIRECTIVE_PROCEDURE_NAME;     return "#procedure_name";
      case .DIRECTIVE_EXISTS;             return "#exists";
   }

   return tprint("%", kind);
}

//
// using a.b[i].c;  is  p := *a.b[i]; using p.c;  if b is in buffer memory. the address of a local array cant be stored, there it is  index := i; using a.b[index].c;
// a pointer that is read from memory (using a.p; or using p.q.c;) is read once too.
// a pointer variable is not: using p; (or p.c, or p.*) p = q; the members are the ones of q after that.
// variables: the ones that are made here. they get their value where the using is (see the .USING case of GenerateInstructions).
//
EvaluateUsingBaseOnce :: (data: *CompilationData, node: *Code_Node, variables: *[..] *Code_Declaration) -> *Code_Node {
   MakeVariable :: (data: *CompilationData, value: *Code_Node, name: string, variables: *[..] *Code_Declaration) -> *Code_Node {
      declaration := New(Code_Declaration);
      declaration.location = value.location;
      declaration.type = value.type;
      declaration.name = name;
      declaration.expression = value;
      DetermineCodeNodeTypes(data, declaration);
      array_add(variables, declaration);

      ident := New(Code_Ident);
      ident.location = value.location;
      ident.type = value.type;
      ident.name = name;
      ident.resolved_declaration = declaration;
      return ident;
   }

   if IsScopeAccess(node)  return EvaluateUsingBaseOnce(data, SkipScopeAccess(node), variables);

   if node.kind == {
      case .IDENT;
         return node;

      case .UNARY_OPERATOR;
         cuo := cast(*Code_Unary_Operator) node;
         subexpression := EvaluateUsingBaseOnce(data, cuo.subexpression, variables);
         result := cuo;
         if (subexpression != cuo.subexpression) {
            result = New(Code_Unary_Operator);
            result.* = cuo.*;
            result.subexpression = subexpression;
         }
         if (result.type.type == .POINTER && result.operator_type != #char "*") return MakeVariable(data, result, "__using_pointer__", variables);
         return result;

      case .CAST;
         cc := cast(*Code_Cast) node;
         expression := EvaluateUsingBaseOnce(data, cc.expression, variables);
         if (expression == cc.expression) return node;
         result := New(Code_Cast);
         result.* = cc.*;
         result.expression = expression;
         return result;

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;
         isSubscript := cbo.operator_type == .ARRAY_SUBSCRIPT;
         assert(isSubscript || cbo.operator_type == #char ".", "using this expression is not supported. declare a variable with its value (or its address) and use that. loc: %", GetLocationString(node));

         if (isSubscript && node.type.type == .POINTER) return MakeVariable(data, node, "__using_pointer__", variables);

         if (isSubscript && GetLValueStorageClass(data, node) == .PhysicalStorageBuffer) {
            pointerType := New(Type_Info_Pointer);
            pointerType.type = .POINTER;
            pointerType.runtime_size = 8;
            pointerType.pointer_to = node.type;

            address := New(Code_Unary_Operator);
            address.location = node.location;
            address.type = pointerType;
            address.operator_type = #char "*";
            address.subexpression = node;

            element := New(Code_Unary_Operator);
            element.location = node.location;
            element.type = node.type;
            element.operator_type = .POINTER_DEREFERENCE;
            element.subexpression = MakeVariable(data, address, "__using_element__", variables);
            return element;
         }

         left := EvaluateUsingBaseOnce(data, cbo.left, variables);
         right := cbo.right;
         if isSubscript {
            _, isConstant := EvaluateConstant(data, right);
            if (!isConstant) right = MakeVariable(data, right, "__using_index__", variables);
         }

         result := cbo;
         if (left != cbo.left || right != cbo.right) {
            result = New(Code_Binary_Operator);
            result.* = cbo.*;
            result.left = left;
            result.right = right;
         }
         if (result.type.type == .POINTER) return MakeVariable(data, result, "__using_pointer__", variables);
         return result;
   }

   assert(false, "using this expression is not supported. declare a variable with its value (or its address) and use that. loc: %", GetLocationString(node));
   return null;
}

// a using statement, and the expression its members are accessed through
UsingInScope :: struct {
   node: *Code_Using;
   base: *Code_Node;
}

DetermineUsingType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cu := cast(*Code_Using) node;
   base := cu.expression;

   // the compiler resolves the names to the members of spirvIntrinsics, which are the variables and the functions of the module. there is nothing to access them through
   if (IsIntrinsicsVariable(base)) {
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   // using x: T; declares x
   if (base.kind == .DECLARATION) {
      declaration := cast(*Code_Declaration) base;
      DetermineCodeNodeTypes(data, declaration);

      ident := New(Code_Ident);
      ident.base = declaration.base;
      ident.kind = .IDENT;
      ident.type = declaration.type;
      ident.name = declaration.name;
      ident.resolved_declaration = declaration;
      base = ident;
   }

   DetermineCodeNodeTypes(data, base);

   // using a scope (using Macro(); or using s;). the compiler resolves the names in it, they refer to the declarations bound in the scope
   if (base.type != null && base.type.type == .SCOPE) {
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   // the members are accessed through the expression where they are used (see GetUsingAccess), so it is evaluated there, every time.
   // an expression that does something (a call) would be evaluated once by jai.
   assert(!ContainsCall(base), "using an expression that has a call is not supported. declare a variable with its value and use that. loc: %", GetLocationString(node));

   // using array[i];  jai finds the element once, where the using is. if i changes after that the members are still the ones of the same element.
   variables: [..] *Code_Declaration;
   base = EvaluateUsingBaseOnce(data, base, *variables);
   if (variables.count > 0) TableAdd(*data.usingVariables, cu, variables);
   DetermineCodeNodeTypes(data, base);

   array_add(*data.usingStack, .{ cu, base });

   TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
   return cast(*Type_Info) void;
}

DetermineLiteralType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cl := cast(*Code_Literal) node;

   // maybe i should determine the type of parent nodes from somewhere else.
   // like for example if it is a declaration then from the decalration notes.
   // maybe for this kind of things i need a seperate entry in the CompilationData.codeNodeTypes
   // that says that i should ignore the type of this node.
   //       - apila, 25/04/26
   // null. a pointer like any other pointer that doesnt say otherwise, PhysicalStorageBuffer
   if (cl.value_type == .POINTER) {
      type := ConvertJaiTypeIfNecessary(node.type, string.[]);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   // true and false inside an untyped struct literal have no type (void)
   if (cl.value_type == .BOOLEAN && UnwindVariantsAllTheWay(node.type).type != .BOOL) {
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) bool);
      return cast(*Type_Info) bool;
   }

   // this is not sufficient.
   // if struct has members of type pointers then to be able to correctly determine the type of the member
   // i need to pass the Type_Info_Struct to the members through DetermineCodeNodeTypes.
   //    - apila, 26/04/26
   if (cl.value_type == .STRUCT) {
      if (node.type.type == .STRUCT) return DetermineStructLiteralTypes(data, cl, xx node.type);

      // untyped and not nested in a struct literal (for example inside an array literal). the type is not known here.
      for cl.struct_literal_info.arguments {
         DetermineCodeNodeTypes(data, it);
      }
   } else if (cl.value_type == .ARRAY) {
      // untyped struct literals in an array literal (f32x2.[.{1, 2}]) get the type of the elements
      elementType: *Type_Info;
      if (node.type.type == .ARRAY) elementType = (cast(*Type_Info_Array) node.type).element_type;

      for cl.array_literal_info.array_members {
         if (elementType != null && elementType.type == .STRUCT && it.kind == .LITERAL && (cast(*Code_Literal) it).value_type == .STRUCT && it.type.type != .STRUCT) {
            DetermineStructLiteralTypes(data, xx it, xx elementType);
         } else {
            DetermineCodeNodeTypes(data, it);
         }
      }

      // (*T).[p, q] is an array of TypeInfoPointer like a variable of that type
      type := ConvertJaiTypeIfNecessary(node.type, string.[]);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   TableAdd(*data.codeNodeTypes, node, node.type);
   return node.type;
}

DetermineIdentType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   ci := cast(*Code_Ident) node;
   declaration := ci.resolved_declaration;

   // the jai compiler doesnt resolve identifiers inside untyped struct literals (resolved_declaration is null, only the name is there).
   // resolving it by name would mean reimplementing jai's scope rules so instead the user has to write the type.
   assert(declaration != null, "the jai compiler didnt resolve identifier %. this happens when it is used inside an untyped struct literal (.{ ... }), which is not supported. write the type of the literal instead, for example f32x4.{ ... }. loc: %", ci.name, GetLocationString(ci));

   assert(!IsIntrinsicsVariable(ci), "% is not a value in a shader, only its members can be used (using %; or %.x). loc: %", INTRINSICS_VARIABLE_NAME, INTRINSICS_VARIABLE_NAME, INTRINSICS_VARIABLE_NAME, GetLocationString(ci));

   // a member of a struct that is in scope because of using. the members of spirvIntrinsics are the variables of the module, they are not accessed through it
   memberOf := GetStructOfMemberDeclaration(declaration);
   if (memberOf != null && !(declaration.flags & .IS_CONSTANT) && !IsModuleGlobalVariable(declaration)) {
      access := GetUsingAccess(data, ci, memberOf);
      type := DetermineCodeNodeTypes(data, access);
      TableAdd(*data.usingAccesses, ci, access);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   builtinIndex := GetBuiltinVariableIndex(.{ type = .Variable, variable.declaration = declaration });
   if (builtinIndex != -1) {
      builtin := BUILTIN_VARIABLES[builtinIndex];
      assert(IsBuiltinVariableAvailable(builtin, data.shaderType), "% is not available in % shaders. loc: %", builtin.name, data.shaderType, GetLocationString(ci));
   }

   declarationType := DetermineCodeNodeTypes(data, declaration);

   // a global variable is one this module declares (images, the builtins...) or one whose note says which memory it is in.
   // a variable that is private to an invocation has to be declared in the shader.
   if ((declaration.flags & .IS_GLOBAL) && !(declaration.flags & .IS_CONSTANT) && !IsModuleGlobalVariable(declaration)) {
      if (!IsNotedVariable(declaration)) {
         assert(false, "% is a global variable without a note. a global variable has to be @%, @%, @%, @%, @%, @%, @% or @%, other variables have to be declared in the shader. loc: %, declaration: %", ci.name, RAY_PAYLOAD_QUALIFIER, INCOMING_RAY_PAYLOAD_QUALIFIER, WORKGROUP_QUALIFIER, TASK_PAYLOAD_QUALIFIER, HIT_ATTRIBUTE_QUALIFIER, CALLABLE_DATA_QUALIFIER, INCOMING_CALLABLE_DATA_QUALIFIER, HIT_OBJECT_ATTRIBUTE_QUALIFIER, GetLocationString(ci), GetLocationString(declaration));
      }

      if (!table_contains(*data.declaredVariables, declaration))  DeclareNotedVariable(data, declaration, .{ type = .Variable, variable.declaration = declaration });
   }

   //
   // dirty way to do what i want to do.
   // what i want to do:
   // since i now have TypeInfoDecorationlessCopyOfStruct, i need to update the types accordingly.
   // simply i want to get the type from its declaration but .DECLARATION case in this function assumes that declaration is done inside the shader function
   // because this function determines code node types only within the shader functions. so .DECLARATION creates a TypeInfoDecorationlessCopyOfStruct when it sees a struct.
   // but this is not true for builtin types like __Image__. and in the .DECLARATION i don't have a way to know if the declaration is within a function if i were to do something like:
   //       newNodeType := DetermineCodeNodeTypes(data, declaration);
   // so my assumption here is that if the type of declaration is found in data.codeNodeTypes, then it means it is a local declaration and use the type of the declration, otherwise
   // i assume that it is a variable with intrinsic type, so i just used the old code that used to work but im not sure about unwinding. idk man.
   //
   //                                     - apila, 07/06/26
   //

   // found, declarationType := table_find(*data.codeNodeTypes, declaration);
   // newNodeType: *Type_Info;
   // if (found) {
   //    newNodeType = declarationType;
   // } else {
   //    //
   //    // unwinding here because now matrices are #type,distinct.
   //    // and i want to treat them as if they were normal arrays in the code generation.
   //    // but they are distinct types as in a f32x4x4 is not the same as [4] f32x4 if user declares a variable of this type.
   //    // one of them is OpTypeMatrix the other is OpTypeArray.
   //    // and if you consider user defined types (types that are not intrinsic) i think unwinding has no problem with that Clueless.
   //    //
   //    //             - apila, 07/05/26
   //    //
   //    nodeTypeUnwinded := UnwindVariantsUpToDistinct(node.type);
   //    newNodeType = ConvertJaiTypeIfNecessary(nodeTypeUnwinded, declaration.notes);

   //    // im recursing into the expression here if it is constant
   //    if (declaration.flags & .IS_CONSTANT) {
   //       DetermineCodeNodeTypes(data, declaration.expression);
   //    }
   // }

   TableAdd(*data.codeNodeTypes, node, declarationType);
   return declarationType;
}

DetermineBinaryOperatorType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cbo := cast(*Code_Binary_Operator) node;

   if cbo.operator_type == {
      case .TIMES_ASSIGN;        #through;
      case .DIV_ASSIGN;          #through;
      case .MOD_ASSIGN;          #through;
      case .MINUS_ASSIGN;        #through;
      case .PLUS_ASSIGN;         #through;
      case .BITWISE_AND_ASSIGN;  #through;
      case .BITWISE_OR_ASSIGN;   #through;
      case .BITWISE_XOR_ASSIGN;  #through;
      case .SHIFT_LEFT_ASSIGN;   #through;
      case .SHIFT_RIGHT_ASSIGN;  #through;
      case .ROTATE_LEFT_ASSIGN;  #through;
      case .ROTATE_RIGHT_ASSIGN; #through;
      case .LOGICAL_AND_ASSIGN;  #through;
      case .LOGICAL_OR_ASSIGN;   #through;
      case #char "=";
         _ := DetermineCodeNodeTypes(data, cbo.left);
         rightType := DetermineCodeNodeTypes(data, cbo.right);

         TableAdd(*data.codeNodeTypes, node, rightType);
         return rightType;

      case #char "+"; #through;
      case #char "-"; #through;
      case #char "*"; #through;
      case #char "/"; #through;
      case #char "<"; #through;
      case #char ">"; #through;
      case #char "%"; #through;
      case #char "&"; #through;
      case #char "|"; #through;
      case #char "^"; #through;
      case .SHIFT_LEFT;       #through;
      case .SHIFT_RIGHT;      #through;
      case .ROTATE_LEFT;      #through;
      case .ROTATE_RIGHT;     #through;
      case .LESS_OR_EQUAL;    #through;
      case .GREATER_OR_EQUAL; #through;
      case .IS_EQUAL;         #through;
      case .IS_NOT_EQUAL;     #through;
      case .LOGICAL_AND;      #through;
      case .LOGICAL_OR;
         rightType := DetermineCodeNodeTypes(data, cbo.right);
         leftType := DetermineCodeNodeTypes(data, cbo.left);

         if (rightType.type == TYPE_INFO_POINTER_TAG && leftType.type == TYPE_INFO_POINTER_TAG) {
            tipRight := cast(*TypeInfoPointer) rightType;
            tipLeft := cast(*TypeInfoPointer) leftType;

            assert(tipLeft.storageClass == tipRight.storageClass, "tipLeft.storageClass: %, tipRight.storageClass: %", tipLeft.storageClass, tipRight.storageClass);

            // p - q is the number of elements between them (s64)
            if (cbo.operator_type == #char "-") {
               TableAdd(*data.codeNodeTypes, node, node.type);
               return node.type;
            }

            TableAdd(*data.codeNodeTypes, node, rightType);
            return rightType;
         }

         if (rightType.type != TYPE_INFO_POINTER_TAG && leftType.type != TYPE_INFO_POINTER_TAG) {
            TableAdd(*data.codeNodeTypes, node, node.type);
            return node.type;
         }

         // one of them pointer the other is not
         pointerType := ifx rightType.type == TYPE_INFO_POINTER_TAG then rightType else leftType;
         TableAdd(*data.codeNodeTypes, node, pointerType);
         return pointerType;

      case #char ".";
         // E.A (a value of an enum) or Module.x (named module). the type is the type of the right side.
         if (cbo.left.type != null && cbo.left.type.type == .TYPE) {
            assert(cbo.right.kind == .IDENT, "kind: %", cbo.right.kind);
            ci := cast(*Code_Ident) cbo.right;
            rightType := DetermineCodeNodeTypes(data, ci.resolved_declaration);

            // normally i dont add the type of the right node to the table since i dont use it when generating instructions.
            // but this is an exception, i do use it.
            TableAdd(*data.codeNodeTypes, cbo.right, rightType);

            TableAdd(*data.codeNodeTypes, node, rightType);
            return rightType;
         }

         leftType := DetermineCodeNodeTypes(data, cbo.left);

         if leftType.type == {
            case TYPE_INFO_POINTER_TAG; #through;
            case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG; #through;
            case .ARRAY; #through;
            case .STRUCT; {
               tis: *Type_Info_Struct;
               if leftType.type == {
                  case TYPE_INFO_POINTER_TAG; {
                     tip := cast(*TypeInfoPointer) leftType;
                     if (tip.pointerTo.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) {
                        tis = (cast(*TypeInfoDecorationlessCopyOfStruct) tip.pointerTo).copyOf;
                     } else {
                        assert(tip.pointerTo.type == .STRUCT, "type: %, loc: %", TypeName(tip.pointerTo), GetLocationString(node));
                        tis = xx tip.pointerTo;
                     }
                  }

                  case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG; {
                     tidcos := cast(*TypeInfoDecorationlessCopyOfStruct) leftType;
                     tis = tidcos.copyOf;
                  }

                  case .STRUCT; {
                     tis = xx leftType;
                  }

                  // array.data or array.count
                  case .ARRAY; {
                     tia := leftType.(*Type_Info_Array);
                     tis = GetArrayViewTypeInfo(tia.element_type);
                  }

                  case; assert(false);
               }

               assert(cbo.right.kind == .IDENT, "cbo.right.kind: %", cbo.right.kind);
               right := cast(*Code_Ident) cbo.right;

               path, member := GetMemberPath(tis, right.name);
               assert(path.count > 0, "% is not a member of %. loc: %", right.name, tis.name, GetLocationString(right));

               notes := member.notes;
               newMemberType := ConvertJaiTypeIfNecessary(member.type, notes);
               pointsToDecorationless := leftType.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) leftType).pointerTo.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
               if (leftType.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG || pointsToDecorationless) newMemberType = GetFunctionStorageClassType(newMemberType);

               TableAdd(*data.codeNodeTypes, node, newMemberType);
               return newMemberType;
            }

            case; assert(false, "% has no members in a shader. loc: %", TypeName(leftType), GetLocationString(node));
         }

      case .ARRAY_SUBSCRIPT;
         leftType := DetermineCodeNodeTypes(data, cbo.left);
         _ := DetermineCodeNodeTypes(data, cbo.right);

         leftType = UnwindVariantsAllTheWay(leftType);

         if leftType.type == {
            case .ARRAY; {
               tia := cast(*Type_Info_Array) leftType;
               TableAdd(*data.codeNodeTypes, node, tia.element_type);
               return tia.element_type;
            }

            case TYPE_INFO_POINTER_TAG; {
               tip := cast(*TypeInfoPointer) leftType;
               TableAdd(*data.codeNodeTypes, node, tip.pointerTo);
               return tip.pointerTo;
            }

            case TYPE_INFO_RUNTIME_ARRAY_TAG; {
               tira := cast(*TypeInfoRuntimeArray) leftType;
               TableAdd(*data.codeNodeTypes, node, tira.elementType);
               return tira.elementType;
            }

            case; assert(false, "[] of % is not supported. (an operator procedure cant be used either, the jai compiler doesnt tell the metaprogram which one is called. call a procedure instead). loc: %", TypeName(leftType), GetLocationString(node)); return null;
         }


      case; assert(false, "operator % is not supported in a shader. loc: %", OperatorToString(cbo.operator_type), GetLocationString(node));
   }

   assert(false, "didnt return! kind: %", node.kind);
   return null;
}

DetermineProcedureHeaderType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cph := cast(*Code_Procedure_Header) node;

   // a procedure is being typed while it is being typed: it calls itself (maybe through other procedures)
   for data.proceduresBeingTyped {
      assert(it != cph, "% calls itself (maybe through other procedures). recursion is not allowed in spirv. loc: %", cph.name, GetLocationString(cph));
   }
   array_add(*data.proceduresBeingTyped, cph);
   defer data.proceduresBeingTyped.count -= 1;

   // jai doesnt allow adding notes to the Code_Declaration if it is an argument.
   // thats why i am doing this hack here. i just add the "payload" note to the TraceRay payload.
   //          - apila, 08/09/26
   if(IsTraceRayFunction(cph)) {
      // last argument is the payload
      assert(cph.arguments[cph.arguments.count - 1].type.type == .POINTER);

      notes := NewArray(1, *Code_Note);
      notes[0] = New(Code_Note);
      notes[0].text = RAY_PAYLOAD_QUALIFIER;
      cph.arguments[cph.arguments.count - 1].notes = notes;
   }

   for cph.arguments {
      DetermineCodeNodeTypes(data, it);
   }

   for cph.returns {
      DetermineCodeNodeTypes(data, it);
   }

   // the body of an intrinsic is its cpu implementation (see cpu.jai), it is not generated
   if (IsIntrinsicProcedure(cph)) {
      TableAdd(*data.codeNodeTypes, node, node.type);
      return node.type;
   }

   // jai hasnt typechecked the body: it has an error jai reports later (an undefined name...), or it waits for something.
   // the shader cant be compiled, the caller of CompileEntryPoint is told which procedure it is so jai can report the error instead of this.
   if (cph.body_or_null == null) {
      if (data.untypecheckedProcedure == null) data.untypecheckedProcedure = cph;
      TableAdd(*data.codeNodeTypes, node, node.type);
      return node.type;
   }
   assert(cph.body_or_null.block != null);
   DetermineCodeNodeTypes(data, cph.body_or_null.block);

   TableAdd(*data.codeNodeTypes, node, node.type);
   return node.type;
}

DetermineProcedureCallType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cpc := cast(*Code_Procedure_Call) node;
   assert(cpc.resolved_procedure_expression != null, "loc: %", cpc.location);
   assert(cpc.resolved_procedure_expression.kind == .PROCEDURE_HEADER || // constant function
          cpc.resolved_procedure_expression.kind == .IDENT || // not constant function
          cpc.resolved_procedure_expression.kind == .BINARY_OPERATOR, // namespaces
          "kind: %", cpc.resolved_procedure_expression.kind
   );

   header := GetHeaderFromCodeProcedureCall(cpc);

   if (IsMacroProcedure(header)) {
      expansion := cpc.macro_expansion_block;
      assert(expansion != null, "macro call has no expansion: %", header.name);
      array_add(*data.macroExpansionCalls, cpc);
      defer data.macroExpansionCalls.count -= 1;
      DetermineCodeNodeTypes(data, expansion);

      // the type of the call is the declared return type of the macro, not the type of the expression returned. (return 0 in a macro that returns f32)
      returnTypeIdentifier := GetReturnTypeIdentifier(xx header.type);
      returnType := ifx returnTypeIdentifier.type == .Void then cast(*Type_Info) void else returnTypeIdentifier._type;
      TableAdd(*data.codeNodeTypes, node, returnType);
      return returnType;
   }

   // DebugPrint(format, ..args): the format is a constant string and the arguments are cast to Any. their types are the types of what is cast (see GenerateDebugPrint)
   if (IsDebugPrint(header)) {
      for GetDebugPrintArguments(cpc)  DetermineCodeNodeTypes(data, it);
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   // before the procedure is typed, its parameters that are given an array that cant be viewed are that array,
   // and its pointer parameters that are given a pointer to a local (workgroup...) variable are pointers to that memory
   BindArrayArguments(data, cpc, header);
   BindPointerArguments(data, cpc, header);

   // recurse into the procedure
   DetermineCodeNodeTypes(data, header);

   for cpc.arguments_unsorted {
      DetermineCodeNodeTypes(data, it.expression);
   }

   // the arguments in the order of the parameters, with the default values filled in. these are the ones generated
   for cpc.arguments_sorted {
      DetermineCodeNodeTypes(data, it);
   }

   if (header.returns.count == 0) {
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   // recursed in to header above which then recurses into the arguments and the returns
   // return count here is 1 as asserted above
   returnType := GetNodeType(header.returns[0]);

   TableAdd(*data.codeNodeTypes, node, returnType);
   return returnType;
}

DetermineDeclarationType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cd := cast(*Code_Declaration) node;

   // a declaration of a type (S :: struct {}), a procedure, code (the body of a for_expansion) or a scope (a macro parameter like caller := #scope_caller) is not a value
   if ((cd.flags & .IS_CONSTANT) && (cd.type.type == .TYPE || cd.type.type == .CODE || cd.type.type == .PROCEDURE || cd.type.type == .SCOPE)) {
      if (IsMacroCall(cd.expression)) DetermineCodeNodeTypes(data, cd.expression); // s :: Macro(); the macro is expanded here (see GenerateDeclaration)
      TableAdd(*data.codeNodeTypes, node, cd.type);
      return cd.type;
   }

   if (cd.expression != null) {
      DetermineCodeNodeTypes(data, cd.expression);
   }

   // a parameter that is given an array that cant be viewed is the array, it has its type (see BindArrayArguments and BindArrayMacroParameter)
   BindArrayMacroParameter(data, cd);
   isArrayParameter, array := table_find(*data.arrayParameters, cd);
   if (isArrayParameter) {
      type := DetermineCodeNodeTypes(data, array);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   // a pointer parameter that is given a pointer to a local (workgroup...) variable points to that memory (see BindPointerArguments)
   isPointerParameter, pointerType := table_find(*data.pointerParameters, cd);
   if (isPointerParameter) {
      TableAdd(*data.codeNodeTypes, node, pointerType);
      return pointerType;
   }

   // same for a pointer parameter of a macro, it is the pointer it is given (see GenerateDeclaration)
   if (IsMacroPointerParameter(cd)) {
      argumentType := GetNodeType(cd.expression);
      if (IsNonBufferPointer(argumentType)) {
         TableAdd(*data.codeNodeTypes, node, argumentType);
         return argumentType;
      }
   }

   // some of the intrinsics
   if (false) {
   } else if (cd == meshPrimitivesVariableIdentifier.variable.declaration) {
      assert(data.shaderType == .Mesh, "% only exists in mesh shaders. loc: %", cd.name, GetLocationString(cd));
      tia := CreateTypeInfoArrayFixedSize(type_info(SpirvIntrinsics.MeshPerPrimitive), data.maxPrimitives);
      TableAdd(*data.codeNodeTypes, node, tia);
      return tia;
   } else if (cd == meshVerticesVariableIdentifier.variable.declaration) {
      tia := CreateTypeInfoArrayFixedSize(type_info(SpirvIntrinsics.MeshPerVertex), data.maxVertices);
      TableAdd(*data.codeNodeTypes, node, tia);
      return tia;
   } else if (GetMeshPrimitiveIndicesIndex(.{ type = .Variable, variable.declaration = cd }) != -1) {
      indicesIndex := GetMeshPrimitiveIndicesIndex(.{ type = .Variable, variable.declaration = cd });
      assert(data.shaderType == .Mesh, "% only exists in mesh shaders", cd.name);
      assert(indicesIndex == cast(int) data.primitiveTopology, "% is for % mesh shaders, this one outputs %", cd.name, MESH_PRIMITIVE_INDICES[indicesIndex].topology, data.primitiveTopology);

      tia := CreateTypeInfoArrayFixedSize(GetArrayElementType(cd), data.maxPrimitives);
      TableAdd(*data.codeNodeTypes, node, tia);
      return tia;
   } else if (cd == data.meshVertexOutVariableIdentifier.variable.declaration) {
      elementType := GetInterfaceType(GetArrayElementType(cd));
      tia := CreateTypeInfoArrayFixedSize(elementType, data.maxVertices);
      TableAdd(*data.codeNodeTypes, node, tia);
      return tia;
   } else if (cd == data.meshPrimitiveOutVariableIdentifier.variable.declaration) {
      elementType := GetInterfaceType(GetArrayElementType(cd));
      tia := CreateTypeInfoArrayFixedSize(elementType, data.maxPrimitives);
      TableAdd(*data.codeNodeTypes, node, tia);
      return tia;
   }

   type := ConvertJaiTypeIfNecessary(cd.type, cd.notes);
   storageClass := GetVariableStorageClass(data, .{ type = .Variable, variable.declaration = cd });

   // workgroup variables dont have an explicit layout either (that would need WorkgroupMemoryExplicitLayoutKHR)
   // the task payload is workgroup memory too. the task and the mesh shader declare the same type so they agree on the layout.
   isLocalDeclaration := storageClass == .Function || storageClass == .Workgroup || storageClass == .TaskPayloadWorkgroupEXT;

   // builtins are Input or Output, those dont have an explicit layout either (hittrianglevertexpositions is an array)
   if (GetBuiltinVariableIndex(.{ type = .Variable, variable.declaration = cd }) != -1)  isLocalDeclaration = true;

   if (storageClass == .Workgroup) {
      assert(data.shaderType == .Compute || data.shaderType == .Mesh || data.shaderType == .Task, "workgroup variables only exist in compute, mesh and task shaders. loc: %", GetLocationString(node));
      assert(cd.expression == null, "a workgroup variable cant be initialized, it is shared by all the invocations of the workgroup. loc: %", GetLocationString(node));
   }

   if (storageClass == .TaskPayloadWorkgroupEXT) {
      assert(cd.expression == null, "a @% variable cant be initialized, it is shared by all the invocations of the workgroup and read only in mesh shaders. loc: %", TASK_PAYLOAD_QUALIFIER, GetLocationString(node));
   }

   // i am not sure but this might need to be recursive.
   // that is if a member is also a struct i might need to recurse into it too. idk
   //          - apila, 07/06/26
   //
   // since i dont have a proper vector type, i have to manually check, again.
   //          - apila, 07/06/26
   if (isLocalDeclaration) {
      type = GetFunctionStorageClassType(type);
   }

   // the inputs of a fragment shader (see GetInterfaceType)
   if (storageClass == .Input) {
      type = GetInterfaceType(type);
   }

   TableAdd(*data.codeNodeTypes, node, type);
   return type;
}

DetermineCastType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cc := cast(*Code_Cast) node;

   // cast(T) *x is x. see IsCastOfAddressToPointee
   if (IsCastOfAddressToPointee(cc)) {
      type := DetermineCodeNodeTypes(data, (cast(*Code_Unary_Operator) cc.expression).subexpression);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   castFrom := DetermineCodeNodeTypes(data, cc.expression);

   // you cant change storage classes with casts
   // so the resulting pointer has the same storage class as the casted pointer
   if (cc.type.type == .POINTER) {
      assert(castFrom.type == TYPE_INFO_POINTER_TAG, "a cast of % to a pointer is not supported, only a pointer can be cast to a pointer. loc: %", TypeName(castFrom), GetLocationString(node));
      tipCastFrom := cast(*TypeInfoPointer) castFrom;

      indirectionLevel := GetIndirectionLevelSpirvPointer(tipCastFrom);
      newPointers := NewArray(indirectionLevel, TypeInfoPointer);

      // pointerTo
      for 0..indirectionLevel - 2 {
         newPointers[it].pointerTo = *newPointers[it + 1];
      }
      newPointers[newPointers.count - 1].pointerTo = ConvertJaiTypeIfNecessary(GetBaseType(cc.type), string.[]);

      // storage classes
      storageClasses := FlattenStorageClasses(castFrom);
      assert(storageClasses.count == newPointers.count, "storageClasses.count: %, newPointers.count: %", storageClasses.count, newPointers.count);

      for storageClasses {
         newPointers[it_index].storageClass = it;
      }

      TableAdd(*data.codeNodeTypes, node, *newPointers[0]);
      return *newPointers[0];
   }

   TableAdd(*data.codeNodeTypes, node, cc.type);
   return cc.type;
}

DetermineReturnType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cr := cast(*Code_Return) node;
   for cr.arguments_unsorted {
      DetermineCodeNodeTypes(data, it.expression);
   }

   for cr.arguments_sorted {
      DetermineCodeNodeTypes(data, it);
   }

   // return statement doesnt have any type
   TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
   return cast(*Type_Info) void;
}

DetermineIfType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   ci := cast(*Code_If) node;

   if (ci.if_flags & .IS_STATIC) {
      takenBlock := GetStaticIfTakenBlock(ci);
      if (takenBlock != null) DetermineCodeNodeTypes(data, takenBlock);

      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   if (ci.if_flags & .IS_SWITCH_STATEMENT) {
      DetermineCodeNodeTypes(data, ci.condition);
      for GetSwitchCases(ci) {
         if (it.condition != null) DetermineCodeNodeTypes(data, it.condition);
         DetermineCodeNodeTypes(data, it.then_block);
      }

      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   if (ci.if_flags & .IS_IFX) {
      DetermineCodeNodeTypes(data, ci.condition);
      if (ci.then_block != null) DetermineCodeNodeTypes(data, ci.then_block);
      if (ci.else_block != null) DetermineCodeNodeTypes(data, ci.else_block);

      // a pointer is a buffer pointer, a pointer to other memory cant be chosen at runtime in spirv (the branches are converted to this type, see GenerateIf and DoCast)
      type := ConvertJaiTypeIfNecessary(ci.type, string.[]);
      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   if (ci.condition != null) {
      DetermineCodeNodeTypes(data, ci.condition);
   }

   if (ci.then_block != null) {
      DetermineCodeNodeTypes(data, ci.then_block);
   }

   if (ci.else_block != null) {
      DetermineCodeNodeTypes(data, ci.else_block);
   }

   // this prolly needs to change when i support ifx     - apila, 07/05/26
   TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
   return cast(*Type_Info) void;
}

DetermineWhileType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cw := cast(*Code_While) node;

   if (cw.condition) {
      DetermineCodeNodeTypes(data, cw.condition);
   }

   if (cw.block) {
      DetermineCodeNodeTypes(data, cw.block);
   }

   TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
   return cast(*Type_Info) void;
}

DetermineUnaryOperatorType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cuo := cast(*Code_Unary_Operator) node;
   assert(cuo.subexpression != null);

   subexpressionType := DetermineCodeNodeTypes(data, cuo.subexpression);

   resultType: *Type_Info;
   if cuo.operator_type == {
      case #char "-"; #through;
      case #char "!"; #through;
      case #char "~"; {
         resultType = cuo.type;
      }

      // .A, a value of an enum whose type is inferred
      case #char "."; {
         resultType = subexpressionType;
      }

      case .POINTER_DEREFERENCE; #through;
      case .POSTFIX_DEREFERENCE; {
         assert(subexpressionType.type == TYPE_INFO_POINTER_TAG, "can only derefence a pointer! type: %", subexpressionType.type);

         tip := cast(*TypeInfoPointer) subexpressionType;
         resultType = tip.pointerTo;
      }

      case #char "*"; {
         tip := New(TypeInfoPointer);

         //
         // how can i know the storage class of the subexpression?
         // idk. my brain not working at the moment. but today i learned that having a pointer to something stored in Function storage class is not valid
         // so here im gonna say it is Physical which means pointer stuff only works if the pointer points to somewhere in Physical storage class. this is the restriction of my compiler from now on.
         //
         //          - apila, 29/05/26
         //
         // it is the storage class of the memory the subexpression is in (see GetLValueStorageClass). taking the address of a local variable is still an error, see the .UNARY_OPERATOR case of GenerateInstructions.
         //

         tip.storageClass = GetLValueStorageClass(data, cuo.subexpression);
         tip.pointerTo = subexpressionType;
         resultType = tip;
      }

      case; assert(false, "not yet implemented! type: %", cuo.operator_type);
   }

   TableAdd(*data.codeNodeTypes, node, resultType);
   return resultType;
}

DetermineForType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   cf := cast(*Code_For) node;

   // a for_expansion. the compiler gives its expansion, with the body of the loop inserted
   if (cf.macro_expansion_procedure_call != null) {
      DetermineCodeNodeTypes(data, cf.macro_expansion_procedure_call);
      TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
      return cast(*Type_Info) void;
   }

   DetermineCodeNodeTypes(data, cf.iteration_expression);
   if (cf.iteration_expression_right != null) DetermineCodeNodeTypes(data, cf.iteration_expression_right);

   nodes := GetForLoopNodes(data, cf);

   // the array is the address of the expression or a variable that has its value (see LoopBase)
   if (nodes.baseDeclaration != null) {
      loopBase: LoopBase;
      loopBase.isLValue = IsLValueExpression(data, cf.iteration_expression);

      baseType := GetNodeType(cf.iteration_expression);
      if (loopBase.isLValue) {
         loopBase.storageClass = GetLValueStorageClass(data, cf.iteration_expression);
      } else {
         loopBase.storageClass = .Function;
         baseType = GetFunctionStorageClassType(baseType);
      }

      TableAdd(*data.loopBases, nodes.baseDeclaration, loopBase);
      TableAdd(*data.codeNodeTypes, nodes.baseDeclaration, baseType);
      TableAdd(*data.codeNodeTypes, nodes.base, baseType);
   }

   if (nodes.indexDeclaration != null) DetermineCodeNodeTypes(data, nodes.indexDeclaration);
   if (nodes.element != null) DetermineCodeNodeTypes(data, nodes.element);
   if (nodes.count != null)   DetermineCodeNodeTypes(data, nodes.count);

   //
   // for * array: it is a pointer to the element. it is not a variable, it is the address of array[it_index] (a pointer to a local variable cant be stored in spirv).
   // where it is used it is generated as the address, and it.member as array[it_index].member (see DoDotsAndArraySubscripts).
   //
   if (cf.for_flags & .POINTER) {
      assert(nodes.element != null, "for * over a range. loc: %", GetLocationString(cf));

      pointerType := New(TypeInfoPointer);
      pointerType.pointerTo = GetNodeType(nodes.element);
      pointerType.storageClass = GetLValueStorageClass(data, nodes.element);

      TableAdd(*data.codeNodeTypes, cf.ident_decl, pointerType);
      TableAdd(*data.pointerIterators, cf.ident_decl, cf);
   } else {
      DetermineCodeNodeTypes(data, cf.ident_decl);
   }

   DetermineCodeNodeTypes(data, cf.block);

   TableAdd(*data.codeNodeTypes, node, cast(*Type_Info) void);
   return cast(*Type_Info) void;
}

DetermineExtractType :: (data: *CompilationData, node: *Code_Node) -> *Type_Info {
   ce := cast(*Code_Extract) node;

   // a value of a compound declaration: a, b := F();  or  a, b := x, y;
   if (ce.from != null) {
      type: *Type_Info;
      if (ce.from.kind == .COMMA_SEPARATED_ARGUMENTS) {
         type = DetermineCodeNodeTypes(data, (cast(*Code_Comma_Separated_Arguments) ce.from).arguments[ce.index].node);
      } else if (ce.from.kind != .PROCEDURE_CALL) {
         type = DetermineCodeNodeTypes(data, ce.from); // a, b: s32 = x;
      } else {
         DetermineCodeNodeTypes(data, ce.from);
         header := GetHeaderFromCodeProcedureCall(cast(*Code_Procedure_Call) ce.from);
         type = GetMultipleReturnValueType(cast(*Type_Info_Procedure) header.type, ce.index);
      }

      TableAdd(*data.codeNodeTypes, node, type);
      return type;
   }

   argument := GetMacroExpansionArgument(data, ce.index);
   type := DetermineCodeNodeTypes(data, argument);
   TableAdd(*data.codeNodeTypes, node, type);
   return type;
}

GetArrayViewTypeInfo :: (elementType: *Type_Info) -> *Type_Info_Struct {
   found, result := table_find(*arrayViewTypeInfos, elementType);
   if (found) return result;

   // the only wrong thing here is the type of the data pointer which i fix.
   // it is a copy, the type info of the struct is shared by all the array views.
   base := type_info(struct { count: int; data: *void; });
   result = New(Type_Info_Struct);
   result.* = base.*;
   result.members = array_copy(base.members);

   dataType := New(Type_Info_Pointer);
   dataType.type = .POINTER;
   dataType.runtime_size = 8;
   dataType.pointer_to = elementType;
   result.members[1].type = dataType;

   table_add(*arrayViewTypeInfos, elementType, result);
   return result;
}

arrayViewTypeInfos: Table(*Type_Info, *Type_Info_Struct);

IsTraceRayFunction :: (cph: *Code_Procedure_Header) -> bool {
   return cph.name == TRACE_RAY_FUNCTION_NAME;
}

//
// spirv only allows to break out of (or continue) the innermost loop. to exit a loop from inside a loop that is inside of it (break i; continue i; or a return in a macro),
// the exit is stored in a variable and the inner loops are broken out of one by one. after each loop the variable is checked:
//    pending = exit;   break;          (inner loop)
//    ...
//    // after the inner loop (see EndLoop)
//    switch pending {
//       case exit to a loop outside of this one:   break;
//       case exit to this loop:                    pending = 0; break; (or continue;)
//    }
// the defers of the scopes that are exited must be generated before this.
//
GenerateLoopExit :: (data: *CompilationData, targetIndex: int, isContinue: bool, general: *BuilderType, function: *BuilderType) {
   target := data.loopStack[targetIndex];
   innermost := data.loopStack[data.loopStack.count - 1];

   if (targetIndex == data.loopStack.count - 1) {
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, ifx isContinue then target.continueLabelSSAId else target.mergeLabelSSAId);
      return;
   }

   if (!data.isBlockReachable) return;

   if (data.pendingExitVariableSSAId == 0) {
      // written directly, the variable must exist even if the current block is not reachable. it is zero when the function starts.
      storageClass := SpvStorageClass.Function;
      data.pendingExitVariableSSAId = GetNextSSAId(data);
      WriteSingleInstruction(
         general,
         .Variable,
         GetSSAId(data, .{ type = ._Type, _type = GetPointerType(cast(*Type_Info) s32, storageClass) }),
         data.pendingExitVariableSSAId,
         storageClass,
         GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = 0, bitSize = 32 } })
      );
   }

   code := cast(s32) ((targetIndex + 1) * 2 + cast(int) isContinue);
   for targetIndex + 1..data.loopStack.count - 1 {
      loop := data.loopStack[it];
      array_add_if_unique(*loop.crossingExitCodes, code);
   }

   codeSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = code, bitSize = 32 } });
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, data.pendingExitVariableSSAId, codeSSAId);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, innermost.mergeLabelSSAId);
}

// pops the loop. must be called right after the merge block of the loop is started. continues the exits that go out of the loop (see GenerateLoopExit).
EndLoop :: (data: *CompilationData, function: *BuilderType) {
   loop := pop(*data.loopStack);
   if (loop.crossingExitCodes.count == 0) return;

   assert(data.loopStack.count > 0);
   enclosingIndex := data.loopStack.count - 1;
   enclosing := data.loopStack[enclosingIndex];

   s32TypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) s32 });
   pendingSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Load, s32TypeSSAId, pendingSSAId, data.pendingExitVariableSSAId);

   mergeLabelSSAId := GetNextSSAId(data);
   labels := NewArray(loop.crossingExitCodes.count, SSAId,, temp);
   for * labels  it.* = GetNextSSAId(data);

   operands: [..] Any;
   operands.allocator = temp;
   array_add(*operands, pendingSSAId, mergeLabelSSAId);
   for loop.crossingExitCodes  array_add(*operands, ac(cast(u32) it), ac(labels[it_index]));

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SelectionMerge, mergeLabelSSAId, SpvSelectionControlMask.MaskNone);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Switch, .. operands);

   for code: loop.crossingExitCodes {
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, labels[it_index]);

      targetIndex := code / 2 - 1;
      isContinue := (code % 2) == 1;

      if (targetIndex == enclosingIndex) {
         zeroSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = 0, bitSize = 32 } });
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Store, data.pendingExitVariableSSAId, zeroSSAId);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, ifx isContinue then enclosing.continueLabelSSAId else enclosing.mergeLabelSSAId);
      } else {
         // the exit is for a loop further out. it is in the crossingExitCodes of the enclosing loop too
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, enclosing.mergeLabelSSAId);
      }
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
}

// generates the deferred blocks above "downTo" in CompilationData.deferStack, the last one first. they are not popped, the scope that pushed them pops them when it ends.
// while a block is generated it and the ones above it have run, so they are not in the stack: the stack is what is still pending (see NoteInvocationEnd).
GenerateDefers :: (data: *CompilationData, downTo: int, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) {
   stack := array_copy(data.deferStack);
   defer array_free(stack);

   for < i: downTo..stack.count - 1 {
      data.deferStack.count = i;
      GenerateInstructions(data, stack[i].block, general, function, currentFunction);
   }

   array_copy(*data.deferStack, stack);
}

// a top level statement of a macro expansion. returns false if it is a return, the caller handles it.
GenerateMacroStatement :: (data: *CompilationData, node: *Code_Node, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> bool {
   // return,invoker returns from the procedure, it is generated like any return in it (see GetReturnDepth)
   if (node.kind == .RETURN && GetReturnDepth(data, cast(*Code_Return) node) != 0) return false;

   if (node.kind == .DEFER && (IsMacroCallerScope(data, (cast(*Code_Defer) node).scope_argument))) {
      // it goes under the defers of the macro so it runs after them, when the scope the macro is called from ends
      base := *data.macroDeferBases[data.macroDeferBases.count - 1];
      array_insert_at(*data.deferStack, cast(*Code_Defer) node, base.*);
      base.* += 1;
      return true;
   }

   GenerateInstructions(data, node, general, function, currentFunction);
   return true;
}

// true if s of defer,scope(s) is the scope the innermost macro is called from: s is a parameter of the macro and its argument is #scope_caller.
IsMacroCallerScope :: (data: *CompilationData, scope: *Code_Node) -> bool {
   if (scope == null || scope.kind != .IDENT || data.macroExpansionCalls.count == 0) return false;

   // a parameter of this macro, not of a macro it is in. the parameters are declared at the start of the expansion
   call := data.macroExpansionCalls[data.macroExpansionCalls.count - 1];
   declaration := (cast(*Code_Ident) scope).resolved_declaration;
   if (declaration == null || !array_find(call.macro_expansion_block.statements, declaration)) return false;

   // the argument is the expression of the parameter (caller := #scope_caller), or it is extracted from the call.
   // it must be an argument of this call: a scope that is passed on (Inner(caller)) is the #scope_caller of the outer macro, the caller of the outer macro.
   argument := declaration.expression;
   if (argument != null && argument.kind == .EXTRACT) argument = GetMacroExpansionArgument(data, (cast(*Code_Extract) argument).index);
   if (argument == null || !array_find(call.arguments_sorted, argument)) return false;
   return argument.kind == .DIRECTIVE_GET_SCOPE && (cast(*Code_Directive_Get_Scope) argument).get_scope_type == .CALLER;
}

//
// the GLSL450 memory model lets the driver assume that two variables (or parameters) dont hold buffer pointers to the same memory, unless they are decorated AliasedPointer.
// in jai two pointers can point to the same memory (a := data.inner; b := data.inner;), so every variable that holds a buffer pointer is AliasedPointer,
// and a parameter that is a buffer pointer is Aliased. only the shader data pointer is RestrictPointer.
// pointerType is the type of the variable (a pointer to what it holds), or the type of the parameter.
//
NoteBufferPointerDeclaration :: (data: *CompilationData, ssaId: SSAId, pointerType: *Type_Info, isParameter := false) {
   if (isParameter && IsBufferPointer(pointerType)) {
      array_add(*data.aliasedDeclarations, ssaId);
      return;
   }

   if (pointerType.type != TYPE_INFO_POINTER_TAG) return;
   held := (cast(*TypeInfoPointer) pointerType).pointerTo;
   while (held.type == .ARRAY && (cast(*Type_Info_Array) held).array_type == .FIXED)  held = (cast(*Type_Info_Array) held).element_type;
   if (IsBufferPointer(held))  array_add(*data.aliasedPointerDeclarations, ssaId);
}

// a pointer that is stored as a value is a buffer pointer (a pointer to a local or workgroup variable cant be stored in spirv)
IsBufferPointer :: (type: *Type_Info) -> bool {
   type = UnwindVariantsAllTheWay(type);
   if (type.type == .POINTER) return true;
   return type.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) type).storageClass == .PhysicalStorageBuffer;
}

//
// what a return returns from: 0 is the procedure, n is the macro expansion data.macroExpansionCalls[n - 1].
//    - a return in a macro returns from that macro
//    - return,invoker (and the old `return) returns from the procedure, out of all the macros
//    - a return in inserted code: see GetInsertReturnDepth
//
RETURN_DEPTH_UNKNOWN     :: -1;
RETURN_DEPTH_UNSUPPORTED :: -2;

GetReturnDepth :: (data: *CompilationData, cr: *Code_Return) -> int {
   if (cr.return_flags & (.INVOKER | .IS_BACKTICKED)) return 0;
   if (data.returnDepths.count == 0) return 0;

   depth := data.returnDepths[data.returnDepths.count - 1];
   assert(depth != RETURN_DEPTH_UNKNOWN, "a return in code inserted from a constant (or anything other than #code, a string or a Code parameter of the macro) is not supported, it isnt known what it returns from. loc: %", GetLocationString(cr));
   assert(depth != RETURN_DEPTH_UNSUPPORTED, "a return in code that is written in a macro and given to another macro is not supported (jai returns from the procedure for a #code argument, from the macro for the body of a for loop that has a for_expansion. only the second is supported). loc: %", GetLocationString(cr));
   return depth;
}

//
// what a return in the code of an #insert returns from (see GetReturnDepth). like jai:
//    code written in the procedure (a #code argument, the body of a for loop that has a for_expansion), given to macros:   the procedure
//    code written in the macro that inserts it (#insert #code { ... }, #insert "..."):                                      the macro
//    the body of a for loop written in a macro, inserted by its for_expansion:                                              the macro
// the rest is RETURN_DEPTH_UNSUPPORTED (a #code argument written in a macro returns from the procedure in jai, but how it works isnt known well enough)
// or RETURN_DEPTH_UNKNOWN (code that is a constant...)
//
GetInsertReturnDepth :: (data: *CompilationData, expression: *Code_Node) -> int {
   current := data.macroExpansionCalls.count;
   origin := GetInsertOriginDepth(data, expression);

   if (origin == RETURN_DEPTH_UNKNOWN) return RETURN_DEPTH_UNKNOWN;
   if (origin == current || origin == 0) return origin;
   if (origin == current - 1 && array_find(data.forExpansionCalls, data.macroExpansionCalls[current - 1])) return origin;
   return RETURN_DEPTH_UNSUPPORTED;
}

//
// the macro expansion the code of an #insert was written in (0 is the procedure). RETURN_DEPTH_UNKNOWN if it isnt known.
//    #insert #code { ... }      written here
//    #insert body               body is a Code parameter of the macro: the argument of the call, which is written where the macro is called.
//                               the argument can be a Code parameter of the macro that calls this one, then it is followed to where it is written.
// the compiler copies the code for each parameter, the argument is found by the name of the parameter.
//
GetInsertOriginDepth :: (data: *CompilationData, expression: *Code_Node) -> int {
   depth := data.macroExpansionCalls.count;
   node := expression;

   while true {
      if (node.kind == .DIRECTIVE_CODE) return depth;
      if (node.kind == .LITERAL && (cast(*Code_Literal) node).value_type == .STRING) return depth; // #insert "..."
      if (node.kind != .IDENT || depth == 0) return RETURN_DEPTH_UNKNOWN;

      declaration := (cast(*Code_Ident) node).resolved_declaration;
      call := data.macroExpansionCalls[depth - 1];
      if (declaration == null || !array_find(call.macro_expansion_block.statements, declaration)) return RETURN_DEPTH_UNKNOWN;

      header := GetHeaderFromCodeProcedureCall(call);
      if (header.arguments.count != call.arguments_sorted.count) return RETURN_DEPTH_UNKNOWN;

      argument: *Code_Node;
      for header.arguments  if (it.name == declaration.name) argument = call.arguments_sorted[it_index];
      if (argument == null) return RETURN_DEPTH_UNKNOWN;

      node = argument;
      depth -= 1;
   }

   return RETURN_DEPTH_UNKNOWN;
}

IsMacroProcedure :: (header: *Code_Procedure_Header) -> bool {
   return (header.procedure_flags & .MACRO) != 0;
}

// a call that is expanded (Code_Procedure_Call is also the instantiation of a struct with parameters, which isnt)
IsMacroCall :: (node: *Code_Node) -> bool {
   if (node == null || node.kind != .PROCEDURE_CALL) return false;
   cpc := cast(*Code_Procedure_Call) node;
   return cpc.macro_expansion_block != null;
}

// true if evaluating the expression could do something (a call). anything that isnt a variable, a constant or an operator on them counts as one.
ContainsCall :: (node: *Code_Node) -> bool {
   if (node == null) return false;

   if node.kind == {
      case .IDENT;            return false;
      case .LITERAL;          return false;
      case .UNARY_OPERATOR;   return ContainsCall((cast(*Code_Unary_Operator) node).subexpression);
      case .BINARY_OPERATOR;  return ContainsCall((cast(*Code_Binary_Operator) node).left) || ContainsCall((cast(*Code_Binary_Operator) node).right);
      case .CAST;             return ContainsCall((cast(*Code_Cast) node).expression);
   }

   return true;
}

// x :: Macro(); where the macro has a return,macro_constant. the value is constant but the macro is expanded where the declaration is (see GenerateDeclaration).
// the value is the expression of the return, it is a constant so it is generated without the rest of the expansion.
GetMacroConstantValue :: (call: *Code_Procedure_Call) -> *Code_Node {
   mr := GetMacroExpansionReturn(call.macro_expansion_block);
   assert(mr != null && (mr.return_flags & .MACRO_CONSTANT) && mr.arguments_unsorted.count == 1, "loc: %", GetLocationString(call));
   return mr.arguments_unsorted[0].expression;
}

MacroReturnData :: struct {
   depth:                  int;        // the macro expansion, data.macroExpansionCalls[depth - 1]
   resultVariableSSAId:    SSAId;      // 0 if the macro doesnt return a value
   resultType:             *Type_Info; // type of the result variable
   loopIndex:              int;        // the loop the expansion is in (CompilationData.loopStack). a return is a break out of it
}

// true if the statement of a macro has a return in it (a return of the macro, the statements of a macro dont have procedures in them).
// inserted code can return from the macro too (see GetInsertReturnDepth). so can the body of a for loop that has a for_expansion, it is in the block of the Code_For.
ContainsReturn :: (node: *Code_Node) -> bool {
   if (node == null) return false;

   if node.kind == {
      case .RETURN;  return true;
      case .DIRECTIVE_INSERT;  return ContainsReturn((cast(*Code_Directive_Insert) node).expansion);
      case .BLOCK;
         for (cast(*Code_Block) node).statements  if ContainsReturn(it) return true;
      case .IF;
         ci := cast(*Code_If) node;
         if (ci.if_flags & .IS_STATIC) return ContainsReturn(GetStaticIfTakenBlock(ci));
         return ContainsReturn(ci.then_block) || ContainsReturn(ci.else_block);
      case .CASE;    return ContainsReturn((cast(*Code_Case) node).then_block);
      case .WHILE;   return ContainsReturn((cast(*Code_While) node).block);
      case .FOR;     return ContainsReturn((cast(*Code_For) node).block);
   }

   return false;
}

// true if the macro returns from somewhere other than its last top-level statement, for example from inside an if.
MacroHasEarlyReturn :: (expansion: *Code_Block) -> bool {
   for expansion.statements {
      isLast := it_index == expansion.statements.count - 1;
      if (isLast && it.kind == .RETURN) continue;
      if (ContainsReturn(it)) return true;
   }

   return false;
}

GetMacroExpansionReturn :: (expansion: *Code_Block) -> *Code_Return {
   result: *Code_Return = null;

   for expansion.statements {
      if (it.kind != .RETURN) continue;

      assert(result == null, "a macro expansion may only have one top-level return");
      result = cast(*Code_Return) it;
   }

   return result;
}

GetMacroExpansionArgument :: (data: *CompilationData, index: s64) -> *Code_Node {
   assert(data.macroExpansionCalls.count > 0, "Code_Extract appeared outside a macro expansion");
   assert(index >= 0);

   // the index is the index of the parameter, so it indexes the arguments in the order of the parameters (named arguments and defaults are already placed by the compiler).
   call := data.macroExpansionCalls[data.macroExpansionCalls.count - 1];
   assert(index < call.arguments_sorted.count, "macro argument index: %, count: %", index, call.arguments_sorted.count);
   return call.arguments_sorted[index];
}

//
// caller.x where caller is a Scope (a macro parameter like caller := #scope_caller, or any of the #scope_ directives).
// the compiler resolves x in that scope, so caller.x is x itself: the right side is an identifier that refers to the declaration of x.
// the generation and the questions about a node (its type, if it is an lvalue, if it is constant...) skip the scope and look at x.
// spirvIntrinsics.x is the same: x is the member, which is what using spirvIntrinsics; resolves x to (see IsIntrinsicsVariable).
//
IsScopeAccess :: (node: *Code_Node) -> bool {
   if (node == null || node.kind != .BINARY_OPERATOR) return false;
   cbo := cast(*Code_Binary_Operator) node;
   if (cbo.operator_type != #char ".") return false;
   return (cbo.left.type != null && cbo.left.type.type == .SCOPE) || IsIntrinsicsVariable(cbo.left);
}

SkipScopeAccess :: (node: *Code_Node) -> *Code_Node {
   while IsScopeAccess(node)  node = (cast(*Code_Binary_Operator) node).right;
   return node;
}

UnwindVariantsUpToDistinct :: #bake_arguments UnwindVariants(ignoreDistinct = false);
UnwindVariantsAllTheWay :: #bake_arguments UnwindVariants(ignoreDistinct = true);

//
// the jai compiler doesnt fold constants. N :: 4 * 2; is given to the metaprogram as the binary operator, not as 8.
// spirv constants must be literals (OpSpecConstantOp could do some of it but not everything), so constant expressions are evaluated here.
// only what is needed for numbers is implemented: literals, constants, values of enums, unary and binary operators, casts and size_of.
// anything else is not a constant as far as this compiler is concerned and its instructions are generated as usual.
//
ConstantValue :: struct {
   kind: enum u8 {
      Int;
      Float;
      Bool;
   };

   bits:     u64;     // Int. sign extended to 64 bits if the type is signed
   _float64: float64; // Float
   _bool:    bool;    // Bool
}

// returns false if the node is not a constant (or it is a constant this function doesnt know how to evaluate)
EvaluateConstant :: (data: *CompilationData, node: *Code_Node) -> ConstantValue, bool {
   if (IsScopeAccess(node)) { value, isConstant := EvaluateConstant(data, SkipScopeAccess(node)); return value, isConstant; }
   INT   :: (bits: u64)     -> ConstantValue #expand { return .{ kind = .Int,   bits = bits }; }
   FLOAT :: (f: float64)    -> ConstantValue #expand { return .{ kind = .Float, _float64 = f }; }
   BOOL  :: (b: bool)       -> ConstantValue #expand { return .{ kind = .Bool,  _bool = b }; }

   if (node == null) return .{}, false;

   if node.kind == {
      case .LITERAL;
         cl := cast(*Code_Literal) node;
         if (cl.value_type == .BOOLEAN) return BOOL(cl._u64 != 0), true;
         if (cl.value_type != .NUMBER) return .{}, false;

         // like the .LITERAL case of GenerateInstructions, the type decides how the value is stored. number literals inside untyped struct literals have no type, then the flags do.
         type := UnwindEnum(node.type);
         isFloat := ifx type.type == .FLOAT || type.type == .INTEGER then type.type == .FLOAT else (cl.value_flags & .FLOAT) != 0;
         if (isFloat) return FLOAT(cl._float64), true;
         return INT(cl._u64), true;

      case .IDENT;
         declaration := (cast(*Code_Ident) node).resolved_declaration;
         if (declaration == null || !(declaration.flags & .IS_CONSTANT) || declaration.expression == null) return .{}, false;

         valueNode := declaration.expression;
         if (IsMacroCall(valueNode)) valueNode = GetMacroConstantValue(cast(*Code_Procedure_Call) valueNode); // X :: Macro();

         value, isConstant := EvaluateConstant(data, valueNode);
         if (!isConstant) return .{}, false;
         return ConvertConstant(value, declaration.type), true;

      case .TYPE_QUERY;
         ctq := cast(*Code_Type_Query) node;
         if (ctq.query_kind != .SIZE_OF) return .{}, false;
         assert(ctq.type_to_query != null && ctq.type_to_query.result != null, "loc: %", GetLocationString(node));
         return INT(xx ctq.type_to_query.result.runtime_size), true;

      case .CAST;
         cc := cast(*Code_Cast) node;
         value, isConstant := EvaluateConstant(data, cc.expression);
         if (!isConstant) return .{}, false;

         // float to int truncates. other conversions are done by ConvertConstant
         target := UnwindEnum(node.type);
         if (value.kind == .Float && target.type == .INTEGER) {
            tii := cast(*Type_Info_Integer) target;
            if (tii.signed) value = INT(cast,no_check(u64) cast,no_check(s64) value._float64);
            else            value = INT(cast,no_check(u64) value._float64);
         } else if (value.kind == .Bool && target.type == .INTEGER) {
            value = INT(xx value._bool);
         } else if (value.kind == .Bool && target.type == .FLOAT) {
            value = FLOAT(ifx value._bool then 1.0 else 0.0);
         } else if (value.kind == .Int && target.type == .BOOL) {
            value = BOOL(value.bits != 0);
         } else if (value.kind == .Float && target.type == .BOOL) {
            value = BOOL(value._float64 != 0);
         }

         return ConvertConstant(value, node.type), true;

      case .UNARY_OPERATOR;
         cuo := cast(*Code_Unary_Operator) node;
         value, isConstant := EvaluateConstant(data, cuo.subexpression);
         if (!isConstant) return .{}, false;

         if cuo.operator_type == {
            case #char "."; return value, true; // .A, a value of an enum
            case #char "-";
               if (value.kind == .Int)   return ConvertConstant(INT(cast,no_check(u64) -cast,no_check(s64) value.bits), node.type), true;
               if (value.kind == .Float) return FLOAT(-value._float64), true;
            case #char "~";
               if (value.kind == .Int)   return ConvertConstant(INT(~value.bits), node.type), true;
            case #char "!";
               if (value.kind == .Bool)  return BOOL(!value._bool), true;
         }

         return .{}, false;

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;

         // E.A or Module.CONSTANT, or the count of a fixed array
         if (cbo.operator_type == #char ".") {
            // a mesh output is an array view in jai but a fixed array in spirv (and so is a parameter that is given one, see BindArrayArguments)
            leftType := cbo.left.type;
            isTyped, leftNodeType := table_find(*data.codeNodeTypes, cbo.left);
            if (isTyped && IsArrayOfType(leftNodeType, .FIXED)) leftType = leftNodeType;

            if (leftType != null && leftType.type == .ARRAY && (cast(*Type_Info_Array) leftType).array_type == .FIXED && cbo.right.kind == .IDENT && (cast(*Code_Ident) cbo.right).name == "count") {
               return INT(xx (cast(*Type_Info_Array) leftType).array_count), true;
            }

            // a constant declared in a struct, through the type (S.N) or through a value (s.N)
            rightIsConstant := cbo.right.kind == .IDENT && (cast(*Code_Ident) cbo.right).resolved_declaration != null && ((cast(*Code_Ident) cbo.right).resolved_declaration.flags & .IS_CONSTANT);
            if ((leftType == null || leftType.type != .TYPE) && !rightIsConstant) return .{}, false;
            value, isConstant := EvaluateConstant(data, cbo.right);
            return value, isConstant;
         }

         left, leftIsConstant := EvaluateConstant(data, cbo.left);
         if (!leftIsConstant) return .{}, false;
         right, rightIsConstant := EvaluateConstant(data, cbo.right);
         if (!rightIsConstant) return .{}, false;

         // a literal like the 2 in "x * 2" is an Int even if x is a float
         leftType := UnwindEnum(cbo.left.type);
         if (left.kind == .Int && right.kind == .Float)  left = FLOAT(ToFloat64(left, leftType));
         if (right.kind == .Int && left.kind == .Float)  right = FLOAT(ToFloat64(right, UnwindEnum(cbo.right.type)));
         if (left.kind != right.kind) return .{}, false;

         if (left.kind == .Bool) {
            if cbo.operator_type == {
               case .LOGICAL_AND;   return BOOL(left._bool && right._bool), true;
               case .LOGICAL_OR;    return BOOL(left._bool || right._bool), true;
               case .IS_EQUAL;      return BOOL(left._bool == right._bool), true;
               case .IS_NOT_EQUAL;  return BOOL(left._bool != right._bool), true;
            }
            return .{}, false;
         }

         if (left.kind == .Float) {
            a := left._float64;
            b := right._float64;
            if cbo.operator_type == {
               case #char "+";         return FLOAT(a + b), true;
               case #char "-";         return FLOAT(a - b), true;
               case #char "*";         return FLOAT(a * b), true;
               case #char "/";         return FLOAT(a / b), true;
               case #char "<";         return BOOL(a < b), true;
               case #char ">";         return BOOL(a > b), true;
               case .LESS_OR_EQUAL;    return BOOL(a <= b), true;
               case .GREATER_OR_EQUAL; return BOOL(a >= b), true;
               case .IS_EQUAL;         return BOOL(a == b), true;
               case .IS_NOT_EQUAL;     return BOOL(a != b), true;
            }
            return .{}, false;
         }

         // integers. the signedness of the operands decides how division, remainder, shifting right and comparisons work.
         signed := true;
         if (leftType.type == .INTEGER) signed = (cast(*Type_Info_Integer) leftType).signed;

         a := left.bits;
         b := right.bits;
         sa := cast,no_check(s64) a;
         sb := cast,no_check(s64) b;

         result: ConstantValue;
         if cbo.operator_type == {
            case #char "+"; result = INT(a + b);
            case #char "-"; result = INT(a - b);
            case #char "*"; result = INT(a * b);
            case #char "/";
               if (b == 0) return .{}, false;
               result = INT(ifx signed then cast,no_check(u64) (sa / sb) else a / b);
            case #char "%";
               if (b == 0) return .{}, false;
               result = INT(ifx signed then cast,no_check(u64) (sa % sb) else a % b);
            case #char "&";         result = INT(a & b);
            case #char "|";         result = INT(a | b);
            case #char "^";         result = INT(a ^ b);
            // the value is sign extended to 64 bits, so >> of a signed value fills with the sign. a shift by 64 or more is 0 (or all sign bits) in jai, and a result that is wider than the type is cut by ConvertConstant.
            // >>,logical shifts the bits of the type, not the sign extension.
            case .SHIFT_LEFT;       result = INT(a << b);
            case .SHIFT_RIGHT;
               if (cbo.flags & .SHIFT_MARKED_AS_LOGICAL) {
                  bitSize := ifx leftType.type == .INTEGER then leftType.runtime_size * 8 else 64;
                  mask := ifx bitSize == 64 then U64_MAX else (cast(u64) 1 << bitSize) - 1;
                  result = INT((a & mask) >> b);
               } else {
                  result = INT(ifx signed then cast,no_check(u64) (sa >> b) else a >> b);
               }
            // the bits of the type are rotated, the amount wraps around (see DoBinaryArithmetic)
            case .ROTATE_LEFT; #through;
            case .ROTATE_RIGHT;
               bitSize := ifx leftType.type == .INTEGER then leftType.runtime_size * 8 else 64;
               mask := ifx bitSize == 64 then U64_MAX else (cast(u64) 1 << bitSize) - 1;
               amount := b & cast(u64) (bitSize - 1);
               if (cbo.operator_type == .ROTATE_RIGHT) amount = (cast(u64) bitSize - amount) & cast(u64) (bitSize - 1);
               value := a & mask;
               result = INT(ifx amount == 0 then value else (value << amount) | (value >> (cast(u64) bitSize - amount)));
            case #char "<";         return BOOL(ifx signed then sa < sb  else a < b), true;
            case #char ">";         return BOOL(ifx signed then sa > sb  else a > b), true;
            case .LESS_OR_EQUAL;    return BOOL(ifx signed then sa <= sb else a <= b), true;
            case .GREATER_OR_EQUAL; return BOOL(ifx signed then sa >= sb else a >= b), true;
            case .IS_EQUAL;         return BOOL(a == b), true;
            case .IS_NOT_EQUAL;     return BOOL(a != b), true;
            case;                   return .{}, false;
         }

         return ConvertConstant(result, node.type), true;

      case .DIRECTIVE_RUN;
         assert(false, "the jai compiler doesnt give the result of #run to the metaprogram, so it cant be used in a shader. loc: %", GetLocationString(node));
   }

   return .{}, false;
}

ToFloat64 :: (value: ConstantValue, type: *Type_Info) -> float64 {
   assert(value.kind == .Int);
   if (type != null && type.type == .INTEGER && !(cast(*Type_Info_Integer) type).signed) return cast(float64) value.bits;
   return cast(float64) cast,no_check(s64) value.bits;
}

// wraps an integer to the size of the type (and sign extends it if it is signed), an integer becomes a float if the type is float.
ConvertConstant :: (value: ConstantValue, type_: *Type_Info) -> ConstantValue {
   if (type_ == null) return value;
   type := UnwindEnum(type_);

   if (value.kind == .Int && type.type == .FLOAT) {
      return .{ kind = .Float, _float64 = ToFloat64(value, null) };
   }

   if (value.kind == .Int && type.type == .INTEGER && type.runtime_size < 8) {
      bitSize := type.runtime_size * 8;
      mask := (cast(u64) 1 << bitSize) - 1;
      bits := value.bits & mask;

      if ((cast(*Type_Info_Integer) type).signed && (bits & (cast(u64) 1 << (bitSize - 1)))) {
         bits |= ~mask;
      }

      return .{ kind = .Int, bits = bits };
   }

   return value;
}

// the identifier of the constant in spirv. returns false if it cant be a constant of that type (for example if the type is not a scalar)
ConstantToIdentifier :: (value: ConstantValue, type_: *Type_Info) -> Identifier, bool {
   if (type_ == null) return .{}, false;
   type := UnwindEnum(type_);
   info, isNumeric := GetNumericInfo(type);
   if (!isNumeric || info.components != 1) return .{}, false;

   if info.kind == {
      case .Bool;
         if (value.kind != .Bool) return .{}, false;
         return .{ type = .BoolLiteral, boolLiteral = value._bool }, true;

      case .Float;
         if (value.kind == .Bool) return .{}, false;
         f := ifx value.kind == .Float then value._float64 else ToFloat64(value, null);
         return FloatLiteralIdentifier(f, info.bitSize), true;

      case .Signed; #through;
      case .Unsigned;
         if (value.kind != .Int) return .{}, false;
         converted := ConvertConstant(value, type);

         identifier: Identifier = .{ type = .IntLiteral, intLiteral = .{ unsigned = info.kind == .Unsigned, bitSize = info.bitSize } };
         identifier.intLiteral.value._u64 = converted.bits;
         return identifier, true;
   }

   return .{}, false;
}

NumericUses :: struct {
   integers8:  bool;
   integers16: bool;
   floats64:   bool;
   pointers:   [..] *TypeInfoPointer; // every pointer type that was walked through
}

// the scalar types a type has in it (the members of structs, the elements of arrays, what pointers point to...)
VisitedTypes :: Table(*Type_Info, bool);

CollectNumericUses :: (type: *Type_Info, uses: *NumericUses, visited: *VisitedTypes, followPointers := true) {
   if (type == null || table_contains(visited, type)) return;
   table_add(visited, type, true);

   info, isNumeric := GetNumericInfo(type);
   if (isNumeric) {
      if (info.kind == .Bool) uses.integers8 = true; // a bool in memory is a u8, see GetMemoryType
      if ((info.kind == .Signed || info.kind == .Unsigned) && info.bitSize == 8)  uses.integers8  = true;
      if ((info.kind == .Signed || info.kind == .Unsigned) && info.bitSize == 16) uses.integers16 = true;
      if (info.kind == .Float && info.bitSize == 64) uses.floats64 = true;
      return;
   }

   if type.type == {
      case .STRUCT;
         for GetStructMembers(cast(*Type_Info_Struct) type)  CollectNumericUses(ConvertJaiTypeIfNecessary(it.type, it.notes), uses, visited, followPointers);
         if (IsUnion(type)) {
            for GetSpirvStructMembers(cast(*Type_Info_Struct) type)  CollectNumericUses(it.type, uses, visited, followPointers); // the storage
         }
      case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
         CollectNumericUses((cast(*TypeInfoDecorationlessCopyOfStruct) type).copyOf, uses, visited, followPointers);
      case .ARRAY;
         CollectNumericUses((cast(*Type_Info_Array) type).element_type, uses, visited, followPointers);
      case .VARIANT;
         CollectNumericUses(UnwindVariantsAllTheWay(type), uses, visited, followPointers);
      case .POINTER;
         if (followPointers) CollectNumericUses((cast(*Type_Info_Pointer) type).pointer_to, uses, visited, followPointers);
      case TYPE_INFO_POINTER_TAG;
         array_add(*uses.pointers, cast(*TypeInfoPointer) type);
         if (followPointers) CollectNumericUses((cast(*TypeInfoPointer) type).pointerTo, uses, visited, followPointers);
      case TYPE_INFO_RUNTIME_ARRAY_TAG;
         CollectNumericUses((cast(*TypeInfoRuntimeArray) type).elementType, uses, visited, followPointers);
      case .PROCEDURE;
         tip := cast(*Type_Info_Procedure) type;
         for tip.argument_types  CollectNumericUses(it, uses, visited, followPointers);
         for tip.return_types    CollectNumericUses(it, uses, visited, followPointers);
   }
}

// a scalar constant, or a vector constant that has it in every component
SplatConstant :: (scalar: Identifier, type: *Type_Info, components: int) -> Identifier {
   if (components == 1) return scalar;

   result: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = type } };
   result.compositeLiteral.arguments = NewArray(components, *Identifier);
   component := New(Identifier);
   component.* = scalar;
   for * result.compositeLiteral.arguments  it.* = component;
   return result;
}

// a float constant of 32 or 64 bits
FloatLiteralIdentifier :: (value: float64, bitSize: int) -> Identifier {
   if (bitSize == 64) return .{ type = .Float64Literal, float64Literal = value };
   assert(bitSize == 32, "bitSize: %", bitSize);
   return .{ type = .FloatLiteral, floatLiteral = cast(float32) value };
}

// an enum is its integer type in spirv. the values of the enum are constants of that type.
// a variant that is not distinct is its type.
UnwindEnum :: (type_: *Type_Info) -> *Type_Info {
   type := UnwindVariantsUpToDistinct(type_);
   if (type.type == .ENUM) return (cast(*Type_Info_Enum) type).internal_type;
   return type;
}

UnwindVariants :: (type: *Type_Info, ignoreDistinct: bool) -> *Type_Info {
   current := type;
   while (current.type == .VARIANT) {
      tiv := cast(*Type_Info_Variant) current;

      if (!ignoreDistinct && tiv.variant_flags & .DISTINCT) {
         break;
      }

      current = tiv.variant_of;
   }

   return current;
}

GetHeaderFromCodeProcedureCall :: (cpc: *Code_Procedure_Call) -> *Code_Procedure_Header {
   GetHeaderFromCodeIdent :: (ci: *Code_Ident) -> *Code_Procedure_Header #expand {
      declaration := ci.resolved_declaration;
      assert(declaration != null, "% is not resolved. loc: %", ci.name, GetLocationString(ci));
      assert((declaration.flags & .IS_CONSTANT) != 0, "% is a procedure pointer, there are no procedure pointers in spirv. only a procedure that is known at compile time can be called. loc: %", ci.name, GetLocationString(ci));

      typeInst := declaration.type_inst;
      if (typeInst != null && typeInst.type_valued_expression != null && typeInst.type_valued_expression.kind == .PROCEDURE_HEADER)  return xx typeInst.type_valued_expression;

      assert(declaration.expression != null && declaration.expression.kind == .PROCEDURE_HEADER, "the procedure % is not known at compile time. loc: %", ci.name, GetLocationString(ci));
      return xx declaration.expression;
   }

   header: *Code_Procedure_Header;
   if (cpc.resolved_procedure_expression.kind == .IDENT) {
      ci := cast(*Code_Ident) cpc.resolved_procedure_expression;
      header = GetHeaderFromCodeIdent(ci);
   } else if (cpc.resolved_procedure_expression.kind == .PROCEDURE_HEADER) {
      header = cast(*Code_Procedure_Header) cpc.resolved_procedure_expression;
   } else if (cpc.resolved_procedure_expression.kind == .BINARY_OPERATOR) {
      cbo := cast(*Code_Binary_Operator) cpc.resolved_procedure_expression;

      assert(cbo.right.kind == .IDENT, "type: %", cbo.right.type);
      ci := cast(*Code_Ident) cbo.right;

      header = GetHeaderFromCodeIdent(ci);
   } else {
      assert(false, "a call of % is not supported. loc: %", cpc.resolved_procedure_expression.kind, GetLocationString(cpc));
   }

   // an argument with a side effect would be lost
   if (cpc.context_modification != null) {
      for cpc.context_modification.modification_expressions  assert(!ContainsCall(it), "there is no context in a shader, the values given to it after ,, are not evaluated. loc: %", GetLocationString(it));
   }

   return header;
}

// when jblow does the thing in the below comment i need to add #align to vector and matrix types.
//       - apila, 09/06/26

// jblow said on discord that he will move the alignment field from Code_Struct to Type_Info_Struct. so i can properly implement this function
// alignment of a type in the target program.
//
// for structs the compiler computes the alignment (taking #align into account) but in this version Type_Info_Struct.alignment is -1 for the types a
// metaprogram sees. Code_Struct.alignment is filled in though, so it is read from the definition of the struct (see structDefinitions).
alignof :: (type: *Type_Info) -> s64 {
   if type.type == {
      case .INTEGER;    #through;
      case .FLOAT;      #through;
      case .BOOL;       #through;
      case .POINTER;
         return type.runtime_size;

      case .ENUM;
         return (cast(*Type_Info_Enum) type).internal_type.runtime_size;

      case .STRUCT;
         tis := cast(*Type_Info_Struct) type;
         if (tis.alignment >= 1) return tis.alignment;

         // the builtin vectors are also used through the Type_Info of the metaprogram (for example GetNumericType) which is not in structDefinitions.
         // they are structs of scalars without #align so their alignment is the size of a component.
         info, isNumeric := GetNumericInfo(type);
         if (isNumeric) return GetScalarTypeOrVectorElementType(type).runtime_size;

         found, cs := table_find(*structDefinitions, tis);
         assert(found, "the definition of struct % is not known, so its alignment is not known", tis.name);
         assert(cs.alignment >= 1, "the compiler didnt provide the alignment of struct %", tis.name);
         return cs.alignment;

      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         if tia.array_type == {
            case .FIXED;   return alignof(tia.element_type);
            case .VIEW;    return 8; // struct { count: s64; data: *T; }
            case;          assert(false, "array type: %", tia.array_type); return 0;
         }

      case .VARIANT;
         return alignof(UnwindVariantsAllTheWay(type));

      // the types this compiler creates
      case TYPE_INFO_POINTER_TAG;
         return type.runtime_size;

      case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG;
         return alignof((cast(*TypeInfoDecorationlessCopyOfStruct) type).copyOf);

      case TYPE_INFO_RUNTIME_ARRAY_TAG;
         return alignof((cast(*TypeInfoRuntimeArray) type).elementType);

      case .PROCEDURE;
         AssertNotProcedurePointer(type);
   }

   assert(false, "type: %", type.type);
   return 0;
}

//
// a bool in memory
//
// OpTypeBool has no size, it cant be in memory that something outside of the shader sees (buffers, push constants, payloads...). spirv-val doesnt say anything about it,
// but the drivers read and write 4 bytes for it. a bool of jai is a byte. so a bool in memory is a u8 (a bool2 is a u8x2...) that is 0 or 1, and it is converted when it is loaded and stored.
// it is the same for every storage class, and for the members of a struct and the elements of an array that is a value, so the same struct can be copied anywhere.
// only the builtins that are bools (frontfacing, cullPrimitive) are OpTypeBool in memory, they are Input or Output.
//
IsBoolOrBoolVector :: (type: *Type_Info) -> bool {
   if (type.type != .BOOL && type.type != .STRUCT && type.type != .VARIANT) return false;
   info, isNumeric := GetNumericInfo(type);
   return isNumeric && info.kind == .Bool;
}

// the type of a member or an element of this type
GetMemoryType :: (type: *Type_Info) -> *Type_Info {
   if (!IsBoolOrBoolVector(type)) return type;
   info := GetNumericInfo(type);
   return GetNumericType(.Unsigned, 8, info.components);
}

// there are no procedure pointers in spirv. without this a member (or an array, or a pointer) of a procedure type would use the OpTypeFunction, which is invalid spirv.
// they are not emulated (an id and a switch) because a buffer the cpu filled has the address of a cpu procedure in it, the wrong procedure would be called silently.
AssertNotProcedurePointer :: (type: *Type_Info, tis: *Type_Info_Struct = null, memberName := "") {
   current := type;
   while true {
      current = UnwindVariantsAllTheWay(current);
      if current.type == {
         case .POINTER;              current = (cast(*Type_Info_Pointer) current).pointer_to;
         case TYPE_INFO_POINTER_TAG; current = (cast(*TypeInfoPointer) current).pointerTo;
         case .ARRAY;                current = (cast(*Type_Info_Array) current).element_type;
         case;                       break;
      }
   }
   if (current.type != .PROCEDURE) return;

   if (tis != null) assert(false, "%.% is a procedure pointer, there are no procedure pointers in spirv. a struct that has one cant be used in a shader, even if the shader doesnt use the member. use an enum and a switch instead", tis.name, memberName);
   assert(false, "there are no procedure pointers in spirv. only a procedure that is known at compile time can be called");
}

// the type an OpTypePointer points to
GetPointeeMemoryType :: (tip: *TypeInfoPointer) -> *Type_Info {
   if (tip.storageClass == .Input || tip.storageClass == .Output) return tip.pointerTo;
   return GetMemoryType(tip.pointerTo);
}

ConvertBoolToMemory :: (data: *CompilationData, b: *BuilderType, ssaId: SSAId, type: *Type_Info) -> SSAId {
   if (!IsBoolOrBoolVector(type)) return ssaId;

   memoryType := GetMemoryType(type);
   info := GetNumericInfo(type);
   one := UnsignedLiteral(1, 1);
   if (info.components > 1) {
      ones: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = memoryType } };
      ones.compositeLiteral.arguments = NewArray(info.components, *Identifier);
      for * ones.compositeLiteral.arguments {
         it.* = New(Identifier);
         it.*.* = one;
      }
      one = ones;
   }

   return EmitValue(data, b, .Select, memoryType, ssaId, GetSSAId(data, one), GetSSAId(data, .{ type = .NullConstant, nullConstant = memoryType }));
}

ConvertBoolFromMemory :: (data: *CompilationData, b: *BuilderType, ssaId: SSAId, type: *Type_Info) -> SSAId {
   if (!IsBoolOrBoolVector(type)) return ssaId;
   return EmitValue(data, b, .INotEqual, type, ssaId, GetSSAId(data, .{ type = .NullConstant, nullConstant = GetMemoryType(type) }));
}

// a constant that is a member or an element of a constant struct or array
GetMemoryConstant :: (identifier: Identifier) -> Identifier {
   if identifier.type == {
      case .BoolLiteral;   return UnsignedLiteral(ifx identifier.boolLiteral then cast(u64) 1 else 0, 1);
      case .NullConstant;  return .{ type = .NullConstant, nullConstant = GetMemoryType(identifier.nullConstant) };

      case .CompositeLiteral;
         if (!IsBoolOrBoolVector(identifier.compositeLiteral.type)) return identifier;
         result: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = GetMemoryType(identifier.compositeLiteral.type) } };
         result.compositeLiteral.arguments = NewArray(identifier.compositeLiteral.arguments.count, *Identifier);
         for * result.compositeLiteral.arguments {
            it.* = New(Identifier);
            it.*.* = GetMemoryConstant(identifier.compositeLiteral.arguments[it_index].*);
         }
         return result;
   }

   return identifier;
}

// use these for everything that can be a bool. type: the type of the value
Store :: (data: *CompilationData, b: *BuilderType, storeTo: SSAId, storeWhat: SSAId, storageClass: SpvStorageClass, type: *Type_Info) {
   if (IsUnionAddress(storeTo)) {
      StoreToUnion(data, b, GetUnionAddress(data, storeTo), storeWhat, type);
      return;
   }
   if (IsVectorPart(storeTo)) {
      StoreVectorPart(data, b, GetVectorPart(data, storeTo), storeWhat);
      return;
   }

   pointerSSAId := storeTo;
   if (storageClass == .PhysicalStorageBuffer) pointerSSAId = GetPointerWithMatrixLayout(data, b, storeTo, type);

   valueSSAId := storeWhat;
   if (storageClass != .Input && storageClass != .Output) valueSSAId = ConvertBoolToMemory(data, b, storeWhat, type);

   operands: [..] Any;
   array_add(*operands, pointerSSAId);
   array_add(*operands, valueSSAId);

   if (storageClass == .PhysicalStorageBuffer) {
      array_add(*operands, SpvMemoryAccessMask.AlignedMask, alignof(type));
   }

   WriteSingleInstructionIfReachable(
      b,
      *data.isBlockReachable,
      .Store,
      .. operands
   );
}

Load :: (data: *CompilationData, b: *BuilderType, typeIdentifier: Identifier, loadFrom: SSAId, storageClass: SpvStorageClass) -> SSAId {
   if (IsUnionAddress(loadFrom)) return LoadFromUnion(data, b, typeIdentifier._type, GetUnionAddress(data, loadFrom));
   if (IsVectorPart(loadFrom))   return LoadVectorPart(data, b, typeIdentifier._type, GetVectorPart(data, loadFrom));

   pointerSSAId := loadFrom;
   if (storageClass == .PhysicalStorageBuffer) pointerSSAId = GetPointerWithMatrixLayout(data, b, loadFrom, typeIdentifier._type);

   isBoolInMemory := storageClass != .Input && storageClass != .Output && typeIdentifier.type == ._Type && IsBoolOrBoolVector(typeIdentifier._type);
   loadedTypeIdentifier := typeIdentifier;
   if (isBoolInMemory) loadedTypeIdentifier._type = GetMemoryType(typeIdentifier._type);

   dereferencedSSAId := GetNextSSAId(data);

   operands: [..] Any;
   array_add(*operands, GetSSAId(data, loadedTypeIdentifier));
   array_add(*operands, dereferencedSSAId);
   array_add(*operands, pointerSSAId);

   if (storageClass == .PhysicalStorageBuffer) {
      array_add(*operands, SpvMemoryAccessMask.AlignedMask, alignof(typeIdentifier._type));
   }

   WriteSingleInstructionIfReachable(
      b,
      *data.isBlockReachable,
      .Load,
      .. operands
   );

   if (isBoolInMemory) return ConvertBoolFromMemory(data, b, dereferencedSSAId, typeIdentifier._type);
   return dereferencedSSAId;
}

//
// the stride of the columns of a matrix can only be given to a member of a struct (MatrixStride), a pointer to a matrix (or to an array of matrices) cant have it.
// so a matrix pointer only knows the stride if it is the result of an access chain that went through a struct. any other one (loaded from memory, p + 1, p[1],
// a cast, the data of an array view...) doesnt: it is valid spirv but every column is the first one.
// such a pointer is cast to a pointer to a struct that has nothing but the matrix, and the matrix is accessed through it.
//
// use this on the pointer before accessing the memory. returns the pointer itself if it doesnt point to matrices or already knows the stride.
// pointeeType: what the pointer points to
//
GetPointerWithMatrixLayout :: (data: *CompilationData, b: *BuilderType, pointerSSAId: SSAId, pointeeType: *Type_Info) -> SSAId {
   if (!IsMatrixOrArrayOfMatrices(pointeeType)) return pointerSSAId;
   if (table_contains(*data.matrixPointersWithLayout, pointerSSAId)) return pointerSSAId;

   wrapperMembers := NewArray(1, Type_Info_Struct_Member);
   wrapperMembers[0].name = "matrix";
   wrapperMembers[0].type = pointeeType;

   wrapper := New(Type_Info_Struct);
   wrapper.type = .STRUCT;
   wrapper.name = "__matrix_wrapper__";
   wrapper.runtime_size = pointeeType.runtime_size;
   wrapper.members = wrapperMembers;

   wrapperSSAId := EmitValue(data, b, .Bitcast, GetPointerType(wrapper, .PhysicalStorageBuffer), pointerSSAId);
   return EmitAccessChain(data, b, GetPointerTypeIdentifier(pointeeType, .PhysicalStorageBuffer), wrapperSSAId, .[S32Constant(data, 0)]);
}

IsMatrixOrArrayOfMatrices :: (type_: *Type_Info) -> bool {
   type := type_;
   while (type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == .FIXED)  type = (cast(*Type_Info_Array) type).element_type;
   return IsMatrixType(type);
}

// this function is used to determine whether i should use OpConstantComposite or OpCompositeConstruct
// so i think it is still fine even if this function returns false all the time
//       - apila, 18/04/26
// a for loop is generated using the existing code for subscripts and member access, so these nodes are created for it:
//    for array  ->  base := *array; index: s64; while index < base.count { it = base[index]; ... index += 1; }
// base is the array the loop iterates, it is not the iteration expression itself because the expression is evaluated once (see LoopBase).
ForLoopNodes :: struct {
   indexDeclaration:  *Code_Declaration; // it_index, or a declaration created by the backend if the loop doesnt have one. null for ranges (they dont have it_index)
   element:           *Code_Node;        // base[index], null for ranges
   count:             *Code_Node;        // base.count for array views, null for ranges and fixed arrays
   baseDeclaration:   *Code_Declaration; // null for ranges
   base:              *Code_Ident;       // refers to baseDeclaration
}

//
// like the cpu backend of jai, the expression a for loop iterates over is evaluated once, before the loop:
//    - if it is an lvalue (a variable, a member, an element, x.*), its address. the count and the elements are read through it in every iteration,
//      so the changes to the array (or to the count and data of an array view) in the loop are seen by the next iterations.
//    - otherwise (a call for example) its value is put in a variable.
// the base of a loop is a declaration created by the backend, whose address is that.
//
// a pointer that is used directly instead of being stored in a variable:
//    - the it of a for * loop, the address of the element in the current iteration
//    - a macro parameter whose argument is a pointer to a payload, a workgroup or a local variable. spirv doesnt allow storing such a pointer.
//    - a procedure parameter that is given such a pointer, it is the OpFunctionParameter (see BindPointerArguments)
// they cant be assigned.
PointerValue :: struct {
   ssaId:      SSAId;
   spirvType:  *Type_Info;
}

LoopBase :: struct {
   isLValue:      bool;
   storageClass:  SpvStorageClass;
   addressSSAId:  SSAId;   // set when the loop is generated
}

GetForLoopNodes :: (data: *CompilationData, cf: *Code_For) -> ForLoopNodes {
   found, nodes := table_find(*data.forLoopNodes, cf);
   if (found) return nodes;

   NewNode :: ($T: Type, kind: Code_Node.Kind, type: *Type_Info, caller := #scope_caller) -> *T #expand {
      result := New(T);
      cf := caller.cf;
      result.base = cf.base; // for the location
      result.kind = kind;
      result.type = type;
      return result;
   }

   isRange := cf.iteration_expression_right != null;

   if (!isRange) {
      nodes.indexDeclaration = cf.index_decl;
      if (nodes.indexDeclaration == null) {
         nodes.indexDeclaration = NewNode(Code_Declaration, .DECLARATION, cast(*Type_Info) s64);
         nodes.indexDeclaration.name = "it_index";
      }

      arrayType := cf.iteration_expression.type;

      // the mesh outputs are array views in jai but fixed arrays in spirv (see GetVariableTypeIdentifier)
      nodeType := GetNodeType(cf.iteration_expression);
      if (arrayType.type == .ARRAY && (cast(*Type_Info_Array) arrayType).array_type == .VIEW && nodeType.type == .ARRAY && (cast(*Type_Info_Array) nodeType).array_type == .FIXED) {
         arrayType = nodeType;
      }

      assert(arrayType.type == .ARRAY, "can only iterate over arrays and ranges. type: %, loc: %", arrayType.*, GetLocationString(cf));
      tia := cast(*Type_Info_Array) arrayType;
      assert(tia.array_type == .FIXED || tia.array_type == .VIEW, "array type: %, loc: %", tia.array_type, GetLocationString(cf));

      index := NewNode(Code_Ident, .IDENT, nodes.indexDeclaration.type);
      index.name = nodes.indexDeclaration.name;
      index.resolved_declaration = nodes.indexDeclaration;

      nodes.baseDeclaration = NewNode(Code_Declaration, .DECLARATION, arrayType);
      nodes.baseDeclaration.name = "for_base";
      nodes.base = NewNode(Code_Ident, .IDENT, arrayType);
      nodes.base.name = nodes.baseDeclaration.name;
      nodes.base.resolved_declaration = nodes.baseDeclaration;

      element := NewNode(Code_Binary_Operator, .BINARY_OPERATOR, tia.element_type);
      element.operator_type = .ARRAY_SUBSCRIPT;
      element.left = nodes.base;
      element.right = index;
      nodes.element = element;

      if (tia.array_type == .VIEW) {
         countIdent := NewNode(Code_Ident, .IDENT, cast(*Type_Info) s64);
         countIdent.name = "count";

         count := NewNode(Code_Binary_Operator, .BINARY_OPERATOR, cast(*Type_Info) s64);
         count.operator_type = #char ".";
         count.left = nodes.base;
         count.right = countIdent;
         nodes.count = count;
      }
   }

   TableAdd(*data.forLoopNodes, cf, nodes);
   return nodes;
}

// the value a declaration without an initializer gets: the default values of the members of a struct (recursively), zero for everything else.
// type can be a decorationless copy of a struct or an array, the result is then converted with OpCopyLogical.
GenerateDefaultValue :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, type: *Type_Info) -> SSAId {
   if (ContainsBufferPointer(GetDecoratedType(type))) {
      ssaId := GenerateDefaultValueWithPointers(data, general, function, currentFunction, GetDecoratedType(type));
      if (type == GetDecoratedType(type)) return ssaId;
      return EmitValue(data, function, .CopyLogical, type, ssaId);
   }

   // zero can be created directly in the decorationless type
   if (!HasDefaultValues(GetDecoratedType(type))) return GetSSAId(data, .{ type = .NullConstant, nullConstant = type });

   jaiType := GetDecoratedType(type);

   identifier := GetDefaultValueIdentifier(data, general, function, currentFunction, jaiType);
   ssaId := GetSSAId(data, identifier);

   if (type != jaiType) {
      convertedSSAId := GetNextSSAId(data);
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .CopyLogical, GetSSAId(data, .{ type = ._Type, _type = type }), convertedSSAId, ssaId);
      return convertedSSAId;
   }

   return ssaId;
}

// a pointer to buffer memory cant be an OpConstantNull, and neither can something that has one in it. (a union is an array of integers, see UnionLayout)
ContainsBufferPointer :: (type: *Type_Info) -> bool {
   if type.type == {
      case .POINTER; #through;
      case TYPE_INFO_POINTER_TAG;
         return true;

      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         return tia.array_type == .VIEW || ContainsBufferPointer(tia.element_type);

      case .STRUCT;
         if (IsNumericVector(type) || IsUnion(type)) return false;
         for GetStructMembers(cast(*Type_Info_Struct) type)  if (ContainsBufferPointer(it.type)) return true;
   }

   return false;
}

// the default value of a type that has pointers in it (see ContainsBufferPointer). it is not a constant, it is made with instructions
GenerateDefaultValueWithPointers :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, type: *Type_Info) -> SSAId {
   if (!ContainsBufferPointer(type)) return GetSSAId(data, GetDefaultValueIdentifier(data, general, function, currentFunction, type));

   NullPointer :: (data: *CompilationData, function: *BuilderType, type: *Type_Info) -> SSAId {
      assert(type.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) type).storageClass == .PhysicalStorageBuffer, "null can only be a PhysicalStorageBuffer pointer");
      return EmitValue(data, function, .ConvertUToPtr, type, GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = 0, bitSize = 64 } }));
   }

   if (type.type == TYPE_INFO_POINTER_TAG) return NullPointer(data, function, type);

   values: [..] SSAId;
   valueTypes: [..] *Type_Info;
   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;
      if (tia.array_type == .VIEW) {
         array_add(*values, GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = 0, bitSize = 64 } }));
         array_add(*values, NullPointer(data, function, GetPointerType(tia.element_type, .PhysicalStorageBuffer)));
      } else {
         element := GenerateDefaultValueWithPointers(data, general, function, currentFunction, ConvertJaiTypeIfNecessary(tia.element_type, string.[]));
         for 1..tia.array_count  array_add(*values, element);
      }
      return EmitValue(data, function, .CompositeConstruct, type, ..values);
   }

   assert(type.type == .STRUCT, "type: %", TypeName(type));
   tis := cast(*Type_Info_Struct) type;
   for GetStructMembers(tis) {
      memberType := ConvertJaiTypeIfNecessary(it.type, it.notes);
      array_add(*valueTypes, memberType);
      defaultValue := GetStructMemberDefaultValue(tis, it_index);
      if (defaultValue == null) {
         array_add(*values, GenerateDefaultValueWithPointers(data, general, function, currentFunction, memberType));
      } else {
         DetermineCodeNodeTypes(data, defaultValue);
         array_add(*values, GenerateInstructions(data, defaultValue, general, function, currentFunction, .{ spirvShouldHaveBeenType = memberType }));
      }
   }
   return EmitStructOrArray(data, function, type, values, valueTypes);
}

// returns a constant
GetDefaultValueIdentifier :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, type: *Type_Info) -> Identifier {
   if (!HasDefaultValues(type)) return .{ type = .NullConstant, nullConstant = type };

   identifier: Identifier = .{ type = .CompositeLiteral, compositeLiteral = .{ type = type } };

   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;
      assert(tia.array_type == .FIXED);

      element := New(Identifier);
      element.* = GetDefaultValueIdentifier(data, general, function, currentFunction, tia.element_type);

      identifier.compositeLiteral.arguments = NewArray(tia.array_count, *Identifier);
      for * identifier.compositeLiteral.arguments  it.* = element;
      return identifier;
   }

   assert(type.type == .STRUCT);
   tis := cast(*Type_Info_Struct) type;
   if (IsUnion(tis)) {
      unionIdentifier := GetUnionDefaultValue(data, general, function, currentFunction, tis);
      return unionIdentifier;
   }

   identifier.compositeLiteral.arguments = NewArray(GetStructMembers(tis).count, *Identifier);

   for GetStructMembers(tis) {
      member := New(Identifier);
      member.* = GetMemberDefaultIdentifier(data, general, function, currentFunction, tis, it_index);
      identifier.compositeLiteral.arguments[it_index] = member;
   }

   return identifier;
}

// the default value of a member from the struct definition, or the default value of its type
GetMemberDefaultIdentifier :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, tis: *Type_Info_Struct, memberIndex: int) -> Identifier {
   member := GetStructMembers(tis)[memberIndex];
   memberType := ConvertJaiTypeIfNecessary(member.type, member.notes);

   defaultValue := GetStructMemberDefaultValue(tis, memberIndex);
   if (defaultValue == null) return GetDefaultValueIdentifier(data, general, function, currentFunction, memberType);

   identifier: Identifier;
   DetermineCodeNodeTypes(data, defaultValue);
   _ := GenerateInstructions(data, defaultValue, general, function, currentFunction, .{ spirvShouldHaveBeenType = memberType }, identifierOut = *identifier);
   assert(identifier.type != .Invalid, "the default value of %.% is not a constant. loc: %", tis.name, member.name, GetLocationString(defaultValue));
   return identifier;
}

// true if zero is not the default value of the type. that is it is a struct (or an array of structs) that has a member with a default value.
HasDefaultValues :: (type: *Type_Info) -> bool {
   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;
      return tia.array_type == .FIXED && HasDefaultValues(tia.element_type);
   }

   if (type.type != .STRUCT || IsNumericVector(type)) return false;

   tis := cast(*Type_Info_Struct) type;
   for GetStructMembers(tis) {
      if (GetStructMemberDefaultValue(tis, it_index) != null) return true;
      if (HasDefaultValues(it.type)) return true;
   }

   return false;
}

IsDecorationlessArray :: (type: *Type_Info) -> bool {
   return type.type == .ARRAY && table_contains(*decorationlessArrays, cast(*Type_Info_Array) type);
}

IsDecorationlessType :: (type: *Type_Info) -> bool {
   return type.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG || IsDecorationlessArray(type);
}

// returns the type a decorationless type is a copy of
GetDecoratedType :: (type: *Type_Info) -> *Type_Info {
   if (type.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) return (cast(*TypeInfoDecorationlessCopyOfStruct) type).copyOf;

   if (type.type == .ARRAY) {
      found, original := table_find(*decorationlessArrays, cast(*Type_Info_Array) type);
      if (found) return original;
   }

   return type;
}

// structs in Function storage class must not have offset decorations, so they use a decorationless copy of the struct.
// (vectors are structs too but they become OpTypeVector so they dont need it)
// this is recursive: the members of a decorationless copy are decorationless too (see WriteTypeOrVariableOrConstant), and so are the elements of arrays.
GetFunctionStorageClassType :: (type: *Type_Info) -> *Type_Info {
   if (type.type == .ARRAY) {
      tia := cast(*Type_Info_Array) type;
      if (IsDecorationlessArray(tia)) return type;

      // an array view is a struct { count; data; }. the elements are in buffer memory, they keep their layout
      if (tia.array_type == .VIEW) {
         newType := New(Type_Info_Array);
         newType.* = tia.*;
         TableAdd(*decorationlessArrays, newType, tia);
         return newType;
      }

      if (tia.array_type != .FIXED) return type;

      newType := New(Type_Info_Array);
      newType.* = tia.*;
      newType.element_type = GetFunctionStorageClassType(tia.element_type);
      TableAdd(*decorationlessArrays, newType, tia);
      return newType;
   }

   if (type.type != .STRUCT || IsNumericVector(type)) return type;
   if (IsRayQueryOrHitObject(type)) return type;

   newType := New(TypeInfoDecorationlessCopyOfStruct);
   newType.runtime_size = type.runtime_size;
   newType.copyOf = xx type;
   return newType;
}

// the inputs and outputs of a stage (the mesh outputs, the fragment inputs) must not have offset decorations either.
// the same struct can also be in a buffer where it needs them, so the interface variables use the decorationless copy of the struct.
GetInterfaceType :: (type: *Type_Info) -> *Type_Info {
   assert(!DoesTypeContainUnion(type), "% has a union in it, an input or output of a stage cant have one: its members would need different locations and interpolation", TypeName(type));
   assert(IsBoolOrBoolVector(type) || !DoesTypeContainBool(type), "% has a bool in it, an input or output of a stage cant have one in spirv. use a u32", TypeName(type));
   return GetFunctionStorageClassType(type);
}

// the block of a static if (#if) that the compiler took. null if no block is taken.
// the other blocks are not typechecked by the compiler so they must be ignored.
GetStaticIfTakenBlock :: (ci: *Code_If) -> *Code_Block {
   assert((ci.if_flags & .IS_STATIC) != 0);

   if (ci.if_flags & .IS_SWITCH_STATEMENT) {
      if (ci.static_if_accepted_case == null) return null;
      return ci.static_if_accepted_case.then_block;
   }

   if (ci.static_if_flags & .EVALUATED_AS_TRUE) return ci.then_block;
   return ci.else_block;
}

// an integer literal of 32 bits or less in the binary. the bits above its size have to be zero if it is unsigned, and the sign if it is signed
GetLiteralWord :: (value: u64, bitSize: s64, unsigned: bool) -> u32 {
   assert(bitSize == 8 || bitSize == 16 || bitSize == 32, "bitSize: %", bitSize);
   shift := 64 - bitSize;
   extended := ifx unsigned then (value << shift) >> shift else cast,no_check(u64) ((cast,no_check(s64) (value << shift)) >> shift);
   return cast(u32) (extended & 0xFFFF_FFFF);
}

// the cases of a switch statement (if x == { case ...; }). the compiler puts them in the then block.
GetSwitchCases :: (ci: *Code_If) -> [] *Code_Case {
   assert((ci.if_flags & .IS_SWITCH_STATEMENT) != 0);

   result := NewArray(ci.then_block.statements.count, *Code_Case);
   for ci.then_block.statements {
      assert(it.kind == .CASE, "kind: %, loc: %", it.kind, GetLocationString(it));
      result[it_index] = cast(*Code_Case) it;
   }

   return result;
}

//
// switch statements:
//    if x == {
//       case 1; ...
//       case 2; ... #through;
//       case;   ...
//    }
// become an OpSwitch. #through is the fallthrough of OpSwitch. the cases are written in the order of the source, so a case falls through to the case written after it.
// a case without a condition is the default. without one the default is the merge block, nothing is executed.
//
// OpSwitch only takes integers. jai requires the conditions of the cases to be constants, so for integers (and enums) they are the literals of OpSwitch.
// for floats and bools the index of the case that matches is selected first (no branching is needed since the conditions are constants), then it is switched on:
//    index := -1;
//    index = ifx x == c2 then 2 else index;   (from the last case to the first, so the first case that matches wins)
//    index = ifx x == c1 then 1 else index;
//    switch index ...
//
GenerateSwitch :: (data: *CompilationData, ci: *Code_If, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) {
   cases := GetSwitchCases(ci);

   selectorType := GetNodeType(ci.condition);
   selectorInfo, selectorIsNumeric := GetNumericInfo(selectorType);
   assert(selectorIsNumeric && selectorInfo.components == 1, "can only switch on integers, floats, bools and enums. type: %, loc: %", selectorType.*, GetLocationString(ci));

   selectorSSAId := GenerateInstructions(data, ci.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = selectorType });

   labels := NewArray(cases.count, SSAId);
   for * labels  it.* = GetNextSSAId(data);
   mergeLabelSSAId := GetNextSSAId(data);

   defaultLabelSSAId := mergeLabelSSAId;
   for cases  if (it.condition == null) defaultLabelSSAId = labels[it_index];

   operands: [..] Any;
   operands.allocator = temp;

   isInteger := selectorInfo.kind == .Signed || selectorInfo.kind == .Unsigned;
   if (isInteger) {
      array_add(*operands, selectorSSAId, defaultLabelSSAId);

      for cases {
         if (it.condition == null) continue;

         literal: Identifier;
         _ := GenerateInstructions(data, it.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = selectorType }, identifierOut = *literal);
         assert(literal.type == .IntLiteral, "the condition of a case must be a constant. loc: %", GetLocationString(it.condition));

         // the literals have the width of the selector
         if (selectorInfo.bitSize == 64) {
            array_add(*operands, ac(literal.intLiteral.value._u64));
         } else {
            array_add(*operands, ac(GetLiteralWord(literal.intLiteral.value._u64, selectorInfo.bitSize, selectorInfo.kind == .Unsigned)));
         }
         array_add(*operands, ac(labels[it_index]));
      }
   } else {
      indexType := cast(*Type_Info) s32;
      indexTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = indexType });
      boolTypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) bool });
      equalOp := GetComparisonOp(.IS_EQUAL, selectorInfo.kind);

      indexSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = -1, bitSize = 32 } });

      for < cases {
         if (it.condition == null) continue;

         caseSSAId := GenerateInstructions(data, it.condition, general, function, currentFunction, .{ spirvShouldHaveBeenType = selectorType });

         matchesSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, equalOp, boolTypeSSAId, matchesSSAId, selectorSSAId, caseSSAId);

         caseIndexSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = it_index, bitSize = 32 } });
         nextIndexSSAId := GetNextSSAId(data);
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Select, indexTypeSSAId, nextIndexSSAId, matchesSSAId, caseIndexSSAId, indexSSAId);
         indexSSAId = nextIndexSSAId;
      }

      array_add(*operands, indexSSAId, defaultLabelSSAId);

      for cases {
         if (it.condition == null) continue;
         array_add(*operands, ac(cast(u32) it_index), ac(labels[it_index]));
      }
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .SelectionMerge, mergeLabelSSAId, SpvSelectionControlMask.MaskNone);
   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Switch, .. operands);

   for cases {
      WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, labels[it_index]);
      GenerateInstructions(data, it.then_block, general, function, currentFunction);

      if (it.marked_as_fallthrough) {
         assert(it_index + 1 < cases.count, "the last case cant fall through. loc: %", GetLocationString(it));
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, labels[it_index + 1]);
      } else {
         WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Branch, mergeLabelSSAId);
      }
   }

   WriteSingleInstructionIfReachable(function, *data.isBlockReachable, .Label, mergeLabelSSAId);
}

// returns, for each member of the struct, the expression that initializes it in the struct literal:
//    the positional argument, or the named argument (.{ member = x }), or the default value of the member from the struct definition.
// null means the member gets the default value of its type (see GetDefaultValueIdentifier).
//
// named arguments are given by the compiler as "member = x" binary operators.
GetStructLiteralMemberExpressions :: (data: *CompilationData, literal: *Code_Literal, tis: *Type_Info_Struct) -> [] *Code_Node {
   assert(literal.value_type == .STRUCT);

   if (HasOverlayArguments(literal, tis)) {
      components, isFlat := FlattenVectorLiteral(data, literal, tis);
      assert(isFlat, "loc: %", GetLocationString(literal));
      return components;
   }

   result := NewArray(GetStructMembers(tis).count, *Code_Node);
   given := NewArray(GetStructMembers(tis).count, bool);

   for literal.struct_literal_info.arguments {
      if (it.kind == .BINARY_OPERATOR && it.(*Code_Binary_Operator).operator_type == #char "=") {
         cbo := cast(*Code_Binary_Operator) it;
         assert(cbo.left.kind == .IDENT, "loc: %", GetLocationString(it));
         name := cbo.left.(*Code_Ident).name;

         memberIndex := -1;
         for member: GetStructMembers(tis) {
            if (member.name == name) {
               memberIndex = it_index;
               break;
            }
         }
         assert(memberIndex != -1, "struct % has no member named %. loc: %", tis.name, name, GetLocationString(it));

         result[memberIndex] = cbo.right;
         given[memberIndex] = true;
      } else if (IsUnion(tis) && it_index == 1) {
         // .{ .Circle, 2 }, the value is of the member the tag selects
         tag, isConstant := EvaluateConstant(data, literal.struct_literal_info.arguments[0]);
         assert(isConstant && tag.kind == .Int, "the tag is not a constant. loc: %", GetLocationString(it));
         memberIndex := GetMemberOfTag(tis, tag.bits);
         assert(memberIndex != -1, "the tag doesnt select a member of %. loc: %", tis.name, GetLocationString(it));
         result[memberIndex] = it;
         given[memberIndex] = true;
      } else {
         assert(it_index < GetStructMembers(tis).count, "too many arguments. loc: %", GetLocationString(it));
         result[it_index] = it;
         given[it_index] = true;
      }
   }

   // the members of a union that are not given dont have a value, see GenerateUnionLiteral
   if (IsUnion(tis)) return result;

   for * result {
      if (!given[it_index]) it.* = GetStructMemberDefaultValue(tis, it_index);
   }

   return result;
}

// whether a vector literal gives a value to an #overlay member: .{ xy = uv, w = 1 }
HasOverlayArguments :: (literal: *Code_Literal, tis: *Type_Info_Struct) -> bool {
   if (!IsNumericVector(tis)) return false;
   for literal.struct_literal_info.arguments {
      name := GetLiteralArgument(it);
      if (name && (GetVectorMember(tis, name, it).flags & .OVERLAY)) return true;
   }
   return false;
}

// "name = value" of a struct literal. the name is empty if the argument is positional
GetLiteralArgument :: (argument: *Code_Node) -> name: string, value: *Code_Node {
   if (argument.kind != .BINARY_OPERATOR || (cast(*Code_Binary_Operator) argument).operator_type != #char "=") return "", argument;
   cbo := cast(*Code_Binary_Operator) argument;
   assert(cbo.left.kind == .IDENT, "loc: %", GetLocationString(argument));
   return (cast(*Code_Ident) cbo.left).name, cbo.right;
}

GetVectorMember :: (tis: *Type_Info_Struct, name: string, node: *Code_Node) -> Type_Info_Struct_Member {
   for GetMembersAndOverlays(tis)  if (it.name == name) return it;
   assert(false, "vector % has no member named %. loc: %", tis.name, name, GetLocationString(node));
   return .{};
}

// the expression of each component of a vector literal that has #overlay arguments: .{ xy = .{ 1, 2 }, w = 3 } is 1, 2, null, 3 (null is zero).
// false if the value of an #overlay member is not a literal, it has no expression for each component then (see GenerateVectorLiteralWithOverlays).
// a component can be given more than once, like in jai the last one is its value.
FlattenVectorLiteral :: (data: *CompilationData, literal: *Code_Literal, tis: *Type_Info_Struct) -> [] *Code_Node, bool {
   result := NewArray(GetVectorComponentCount(tis), *Code_Node);
   for literal.struct_literal_info.arguments {
      name, value := GetLiteralArgument(it);
      member := GetVectorMember(tis, name, it);
      components := GetOverlayComponents(tis, member);
      if (components.count == 1) {
         result[components[0]] = value;
         continue;
      }

      if (value.kind != .LITERAL || (cast(*Code_Literal) value).value_type != .STRUCT) return .[], false;

      memberStruct := cast(*Type_Info_Struct) member.type;
      expressions: [] *Code_Node;
      isFlat := true;
      if (HasOverlayArguments(cast(*Code_Literal) value, memberStruct)) expressions, isFlat = FlattenVectorLiteral(data, cast(*Code_Literal) value, memberStruct);
      else                                                             expressions = GetStructLiteralMemberExpressions(data, cast(*Code_Literal) value, memberStruct);
      if (!isFlat) return .[], false;
      for components  result[it] = expressions[it_index];
   }
   return result, true;
}

// a vector literal that has #overlay arguments and is not a constant: .{ xy = uv * 2, w = 1 }. each argument is evaluated once, in the order they are written
GenerateVectorLiteralWithOverlays :: (data: *CompilationData, literal: *Code_Literal, tis: *Type_Info_Struct, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> SSAId {
   componentType := GetStructMembers(tis)[0].type;
   values := NewArray(GetVectorComponentCount(tis), SSAId,, temp);
   for * values  it.* = GetSSAId(data, .{ type = .NullConstant, nullConstant = componentType });

   for literal.struct_literal_info.arguments {
      name, value := GetLiteralArgument(it);
      member := GetVectorMember(tis, name, it);
      valueSSAId := GenerateInstructions(data, value, general, function, currentFunction, .{ spirvShouldHaveBeenType = member.type });

      components := GetOverlayComponents(tis, member);
      if (components.count == 1) {
         values[components[0]] = valueSSAId;
      } else {
         for components  values[it] = EmitCompositeExtract(data, function, .{ type = ._Type, _type = componentType }, valueSSAId, .[it_index], fromVector = true);
      }
   }

   return EmitValue(data, function, .CompositeConstruct, tis, ..values);
}

// the indices of the members in the order their values are evaluated: the arguments of the literal in the order they are written, then the members that are not given
GetStructLiteralEvaluationOrder :: (literal: *Code_Literal, memberExpressions: [] *Code_Node) -> [] int {
   result: [..] int;
   result.allocator = temp;

   for argument: literal.struct_literal_info.arguments {
      value := argument;
      if (argument.kind == .BINARY_OPERATOR && (cast(*Code_Binary_Operator) argument).operator_type == #char "=") value = (cast(*Code_Binary_Operator) argument).right;

      for memberExpressions  if (it == value) { array_add_if_unique(*result, it_index); break; }
   }

   for memberExpressions  array_add_if_unique(*result, it_index);
   return result;
}

// untyped struct literals nested in a struct literal (.{ member = .{ 1, 2 } }) dont have their type set by the compiler (it is UNTYPED_LITERAL)
// so their type is passed down from the type of the member they initialize.
DetermineStructLiteralTypes :: (data: *CompilationData, literal: *Code_Literal, tis: *Type_Info_Struct) -> *Type_Info {
   found, value := table_find(*data.codeNodeTypes, literal);
   if (found) return value;

   DetermineMember :: (data: *CompilationData, expression: *Code_Node, memberType: *Type_Info) {
      if (expression.kind == .LITERAL && expression.(*Code_Literal).value_type == .STRUCT && expression.type.type != .STRUCT && memberType.type == .STRUCT) {
         DetermineStructLiteralTypes(data, xx expression, xx memberType);
      } else {
         DetermineCodeNodeTypes(data, expression);
      }
   }

   if (HasOverlayArguments(literal, tis)) {
      for literal.struct_literal_info.arguments {
         name, value := GetLiteralArgument(it);
         DetermineMember(data, value, GetVectorMember(tis, name, it).type);
      }
   } else {
      for GetStructLiteralMemberExpressions(data, literal, tis) {
         if (it != null) DetermineMember(data, it, GetStructMembers(tis)[it_index].type);
      }
   }

   TableAdd(*data.codeNodeTypes, literal, tis);
   return tis;
}

// returns null if the member doesnt have a default value (or if it is "---") which means zero initialized.
GetStructMemberDefaultValue :: (tis: *Type_Info_Struct, memberIndex: int) -> *Code_Node {
   cs := GetStructDefinition(tis);
   if (cs == null) return null;

   AssertMemberDefaultIsNotOverridden(tis, cs, memberIndex);

   member := GetStructMembers(tis)[memberIndex];
   cd := GetMemberDeclaration(cs, member.name);
   assert(cd != null, "the declaration of member % of % was not found, so its default value is not known. loc: %", member.name, tis.name, GetLocationString(cs));

   if (cd.flags & .IS_UNINITIALIZED) return null;

   // a, b: s32 = 5;  or  a, b := 5, 6;
   if (cd.expression != null && cd.expression.kind == .EXTRACT) {
      ce := cast(*Code_Extract) cd.expression;
      assert(ce.from != null && ce.from.kind != .PROCEDURE_CALL, "the default value of %.% is not a constant. loc: %", tis.name, member.name, GetLocationString(cd));
      if (ce.from.kind == .COMMA_SEPARATED_ARGUMENTS) return (cast(*Code_Comma_Separated_Arguments) ce.from).arguments[ce.index].node;
      return ce.from;
   }

   return cd.expression;
}

// the definition of a struct. null for the structs that are not defined in the program: the ones made by this compiler, and the vectors and matrices of the metaprogram (see GetNumericType).
// none of them have default values.
GetStructDefinition :: (tis: *Type_Info_Struct) -> *Code_Struct {
   found, cs := table_find(*structDefinitions, tis);
   if (found) return cs;

   assert(IsNumericVector(tis) || IsMatrixType(tis) || begins_with(tis.name, "__") || IsRayQueryOrHitObject(tis), "the definition of struct % is not known, so the default values of its members are not known", tis.name);
   return null;
}

// a statement in a struct can change the default value of a member of a member:
//    Player :: struct { #as using base: Entity; kind = .PLAYER; base.health = 5; }
AssertMemberDefaultIsNotOverridden :: (tis: *Type_Info_Struct, cs: *Code_Struct, memberIndex: int) {
   Visit :: (tis: *Type_Info_Struct, memberIndex: int, statements: [] *Code_Node) {
      for statement: statements {
         if statement.kind == {
            case .IF;
               taken := GetStaticIfTakenBlock(cast(*Code_If) statement);
               if (taken != null) Visit(tis, memberIndex, taken.statements);

            case .DIRECTIVE_INSERT;
               expansion := (cast(*Code_Directive_Insert) statement).expansion;
               if (expansion == null) continue;
               if (expansion.kind == .BLOCK) Visit(tis, memberIndex, (cast(*Code_Block) expansion).statements);
               else                          Visit(tis, memberIndex, .[expansion]);

            case .BINARY_OPERATOR;
               // the first name in a.b[0].c = x;
               target := (cast(*Code_Binary_Operator) statement).left;
               while target.kind == .BINARY_OPERATOR  target = (cast(*Code_Binary_Operator) target).left;
               assert(target.kind == .IDENT, "this statement in struct % is not supported. loc: %", tis.name, GetLocationString(statement));

               path := GetMemberPath(tis, (cast(*Code_Ident) target).name);
               assert(path.count == 0 || path[0] != memberIndex, "% changes the default value of a member of its member %, this is not supported. set the value where the variable is declared instead. loc: %", tis.name, GetStructMembers(tis)[memberIndex].name, GetLocationString(statement));
         }
      }
   }

   Visit(tis, memberIndex, cs.block.statements);
}

// the jai compiler doesnt tell the type of some untyped struct literals (it is UNTYPED_LITERAL): the value of a return (return .{};), a, b = .{}, .{}; and the elements of an untyped array literal (.[.{}, .{}]).
// the ones nested in a struct literal get their type from DetermineStructLiteralTypes.
// wantedType is the type the literal should have, null if it is not known. it is only for the message.
AssertStructLiteralHasType :: (data: *CompilationData, literal: *Code_Literal, wantedType: *Type_Info = null) {
   type := GetNodeType(literal);
   if (type.type == .STRUCT) return;

   suggestion := ifx wantedType != null then tprint("%.{ ... }", TypeName(wantedType)) else "for example f32x4.{ ... }";
   assert(false, "the jai compiler didnt tell the type of this untyped struct literal (.{ ... }), it is not supported here. write the type of the literal instead: %. loc: %", suggestion, GetLocationString(literal));
}

IsStructLiteralConstant :: (data: *CompilationData, literal: *Code_Literal) -> bool {
   // assume result is true and set to false if not constant
   Helper :: (data: *CompilationData, literal: *Code_Literal, result: *bool) {
      if literal.value_type == {
         case .ARRAY; #through;
         case .STRUCT;
            array: [] *Code_Node;
            if (literal.value_type == .STRUCT) {
               type := GetNodeType(literal);
               AssertStructLiteralHasType(data, literal);
               if (HasOverlayArguments(literal, xx type)) {
                  _, isFlat := FlattenVectorLiteral(data, literal, xx type);
                  if (!isFlat) {
                     result.* = false;
                     return;
                  }
               }
               array = GetStructLiteralMemberExpressions(data, literal, xx type);
            } else {
               array = literal.array_literal_info.array_members;
            }

            for array {
               if (it == null) continue; // zero initialized member, OpConstantNull


               // i am being lazy here and saying if it is not literal then gg
               // but thats not true. it could be a constant variable.
               //
               // is there a better way to check if a code node has a compile time constant value?
               //          - apila, 18/04/26
               if (it.kind != .LITERAL) {
                  // constant numbers (N, N * 2, .A, size_of(T)...)
                  _, isConstant := EvaluateConstant(data, it);
                  if (isConstant) continue;

                  result.* = false;
                  return;
               }

               cl := cast(*Code_Literal) it;
               Helper(data, cl, result);
            }

         case .NUMBER; return;
         case .BOOLEAN; return;
         case .STRING; return;

         case .POINTER;
            result.* = false;
            return;

         case .TYPE_INFO;
            result.* = false;
            return;
      }
   }

   assert(literal.value_type == .STRUCT, "type: %", literal.value_type);
   result := true;
   Helper(data, literal, *result);

   return result;
}

GetVariableIdentifier :: (data: *CompilationData, ci: *Code_Ident) -> Identifier {
   return .{ type = .Variable, variable.declaration = ResolveArrayParameter(data, ci.resolved_declaration) };
}

// a jai array view is { count, data } and data is a buffer pointer, so a view can only point to an array in buffer memory (see GenerateArrayViewOfFixedArray).
// the mesh outputs (the first two parameters of the entry point, they are Output variables), workgroup arrays and local arrays cant be viewed.
// a pointer to them cant be a parameter of a function in spirv either (only to Function, Private, Workgroup... memory, and only a variable itself).
// so a [] parameter that is given such an array is the array: the procedure uses the variable directly (it is a global variable).
// the procedures are generated for each entry point, so a parameter is bound to the array of the entry point being compiled.
//    WriteVertex :: (o: [] MeshOutVertex, i: s32) { o[i].uv = ...; }
//    WriteVertex(mOutVertex, 0); // o is mOutVertex in WriteVertex
// a parameter has to be given the same array in every call (in the same entry point), it cant be given such an array in one call and something else in another.
// a local array is not a global variable, it cant be given to a procedure (only to a macro, see BindArrayMacroParameter).
// the builtin outputs (meshvertices, meshprimitives, meshtriangles...) are global variables in jai too, procedures use them directly instead.
BindArrayArguments :: (data: *CompilationData, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header) {
   if (IsIntrinsicProcedure(header)) return;
   if (cpc.arguments_sorted.count != header.arguments.count) return; // varargs, GenerateProcedureCall says they are not supported

   for argument: cpc.arguments_sorted {
      parameter := header.arguments[it_index];
      array := GetBoundArrayArgument(data, argument, isMacro = false);

      isBound, boundTo := table_find(*data.arrayParameters, parameter);
      if (array != null) {
         if (isBound) {
            assert(boundTo == array, "parameter % of % is given % here and % in another call. a parameter that is given an output or a workgroup array has to be given the same array in every call (see BindArrayArguments). loc: %", parameter.name, header.name, array.name, boundTo.name, GetLocationString(argument));
         } else {
            // the procedure is typed by its first call. if that call didnt give such an array, the parameter is a regular one
            assert(!table_contains(*data.codeNodeTypes, parameter), "parameter % of % is given % here and something else in another call. a parameter that is given an output or a workgroup array has to be given it in every call (see BindArrayArguments). loc: %", parameter.name, header.name, array.name, GetLocationString(argument));
            TableAdd(*data.arrayParameters, parameter, array);
         }
      } else {
         assert(!isBound, "parameter % of % is given % in another call and something else here. a parameter that is given an output or a workgroup array has to be given it in every call (see BindArrayArguments). loc: %", parameter.name, header.name, boundTo.name, GetLocationString(argument));
      }
   }
}

// a macro parameter is a declaration in the expansion that is initialized with the argument (a Code_Extract). spirv has the same problem with it:
// the parameter would be a local array view that points to the array. so a macro parameter that is given an array that cant be viewed is that array too.
// the expansion is in the function the macro is called from, so this works for a local array too.
// unlike a procedure, every call has its own expansion, so a macro can be given such an array in one call and something else in another.
//    WriteVertex :: (o: [] MeshOutVertex) #expand { o[0].uv = ...; }
//    WriteVertex(mOutVertex); // o is mOutVertex in this expansion
BindArrayMacroParameter :: (data: *CompilationData, cd: *Code_Declaration) {
   if (cd.expression == null || cd.expression.kind != .EXTRACT) return;
   ce := cast(*Code_Extract) cd.expression;
   if (ce.from != null) return; // a value of a compound declaration, not a macro argument

   array := GetBoundArrayArgument(data, GetMacroExpansionArgument(data, ce.index), isMacro = true);
   if (array != null) table_set(*data.arrayParameters, cd, array);
}

// the declaration of the array that cant be viewed that is given as an argument (also through a parameter that is given one), null if the argument is something else.
// a fixed array is given to a [] parameter with a cast (jai inserts it), a mesh output is already an array view in jai.
GetBoundArrayArgument :: (data: *CompilationData, argument_: *Code_Node, isMacro: bool) -> *Code_Declaration {
   argument := SkipScopeAccess(argument_);
   isFixedArray := false;
   if (argument.kind == .CAST) {
      cc := cast(*Code_Cast) argument;
      if (!IsArrayOfType(argument.type, .VIEW) || !IsArrayOfType(cc.expression.type, .FIXED)) return null;
      argument = SkipScopeAccess(cc.expression);
      isFixedArray = true;
   }

   if (argument.kind != .IDENT) return null;

   // a parameter that is given such an array is passed on, it is the array
   argumentDeclaration := (cast(*Code_Ident) argument).resolved_declaration;
   declaration := ResolveArrayParameter(data, argumentDeclaration);
   if (declaration == null) return null;
   if (declaration != argumentDeclaration) isFixedArray = true;
   assert(!IsBuiltinMeshOutputVariable(declaration), "% cant be passed to a procedure or a macro, it is a global variable, use it directly. loc: %", declaration.name, GetLocationString(argument));

   if (data.shaderType == .Mesh && IsMeshOutputVariable(data, declaration)) return declaration;
   if (!isFixedArray || (declaration.flags & .IS_CONSTANT)) return null;

   // a fixed array in buffer memory is viewed (see GenerateArrayViewOfFixedArray), a variable is not in buffer memory
   storageClass := GetVariableStorageClass(data, .{ type = .Variable, variable.declaration = declaration });
   if (storageClass == .Workgroup) return declaration;
   assert(isMacro || storageClass != .Function, "the local array % cant be given to a [] parameter of a procedure: an array view can only point to an array in a buffer and a procedure cant use the local variables of its caller. make the procedure a macro or make the parameter a fixed array ([N] T). loc: %", declaration.name, GetLocationString(argument));
   if (isMacro && storageClass == .Function) return declaration;
   return null;
}

// the declaration of the array a parameter is given, or the declaration itself if it is not such a parameter (see BindArrayArguments)
ResolveArrayParameter :: (data: *CompilationData, declaration: *Code_Declaration) -> *Code_Declaration {
   isBound, array := table_find(*data.arrayParameters, declaration);
   return ifx isBound then array else declaration;
}

// a pointer is a buffer pointer (PhysicalStorageBuffer). a pointer to a local, workgroup, payload... variable cant be stored in spirv,
// but a pointer to a local or a workgroup variable can be a parameter of a function (the payloads cant, they can only be given to a macro).
// so a pointer parameter that is given such a pointer is a pointer to that storage class, and the procedure uses it directly (see PointerValue).
// the procedures are generated for each entry point, so a parameter is bound to the storage class of the entry point being compiled.
//    Bump :: (x: *f32) { x.* += 1; }
//    local: f32;
//    Bump(*local); // x is a pointer to Function memory in Bump
// a parameter has to be given the same storage class in every call (in the same entry point), it cant be given a local in one call and a buffer pointer in another.
// spirv only allows a variable (or a pointer parameter) itself to be passed, not a pointer into it (*local.member, *array[i], the it of a for * loop).
// such an argument is copied to a new variable before the call and copied back after it (see GeneratePointerArgument).
BindPointerArguments :: (data: *CompilationData, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header) {
   if (IsIntrinsicProcedure(header)) return;
   if (cpc.arguments_sorted.count != header.arguments.count) return; // varargs, GenerateProcedureCall says they are not supported

   for argument: cpc.arguments_sorted {
      parameter := header.arguments[it_index];
      if (parameter.type.type != .POINTER) continue;

      argumentType := DetermineCodeNodeTypes(data, argument);
      pointerType := ifx IsNonBufferPointer(argumentType) then cast(*TypeInfoPointer) argumentType else null;

      isBound, boundTo := table_find(*data.pointerParameters, parameter);
      if (pointerType != null) {
         // the storage classes spirv allows for the pointer arguments of a function call
         storageClass := pointerType.storageClass;
         assert(storageClass == .Function || storageClass == .Private || storageClass == .Workgroup, "a pointer to % memory cant be given to a procedure in spirv (only to a local or a workgroup variable), make the procedure a macro. loc: %", storageClass, GetLocationString(argument));

         if (isBound) {
            assert(boundTo.storageClass == pointerType.storageClass, "parameter % of % is given a pointer to % memory here and to % memory in another call. a pointer parameter that is given a pointer to a local (workgroup...) variable has to be given one in the same storage class in every call (see BindPointerArguments). loc: %", parameter.name, header.name, pointerType.storageClass, boundTo.storageClass, GetLocationString(argument));
         } else {
            // the procedure is typed by its first call. if that call gave a buffer pointer, the parameter is a regular one
            assert(!table_contains(*data.codeNodeTypes, parameter), "parameter % of % is given a pointer to % memory here and a buffer pointer in another call. a pointer parameter that is given a pointer to a local (workgroup...) variable has to be given one in every call, copy the value to a local variable and pass its address instead (see BindPointerArguments). loc: %", parameter.name, header.name, pointerType.storageClass, GetLocationString(argument));
            TableAdd(*data.pointerParameters, parameter, pointerType);
         }
      } else {
         assert(!isBound, "parameter % of % is given a pointer to % memory in another call and something else here. a pointer parameter that is given a pointer to a local (workgroup...) variable has to be given one in the same storage class in every call, copy the value to a local variable and pass its address instead (see BindPointerArguments). loc: %", parameter.name, header.name, boundTo.storageClass, GetLocationString(argument));
      }
   }
}

// the argument of a pointer parameter of a procedure that is a pointer to a local (workgroup...) variable (see BindPointerArguments).
// returns the pointer that is passed. if it is a pointer into a variable, it is a new variable that has a copy of the value and copyBack is set: the value is copied back after the call.
GeneratePointerArgument :: (data: *CompilationData, argument: *Code_Node, parameterType: *TypeInfoPointer, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> SSAId, copyBack: PointerArgumentCopy {
   argumentSpirvType: *Type_Info;
   argumentSSAId := GenerateInstructions(data, argument, general, function, currentFunction, .{ isPointerArgument = true }, spirvType = *argumentSpirvType);
   assert(IsNonBufferPointer(argumentSpirvType) && (cast(*TypeInfoPointer) argumentSpirvType).storageClass == parameterType.storageClass, "the argument is not a pointer to % memory. loc: %", parameterType.storageClass, GetLocationString(argument));

   if (IsMemoryObjectDeclarationArgument(data, argument)) return argumentSSAId, .{};

   pointee := parameterType.pointerTo;
   assert(parameterType.storageClass == .Function, "only a % variable itself can be passed to a procedure, not a pointer into it (spirv doesnt allow it, and the variable is shared so it cant be copied). pass the variable or make the procedure a macro. loc: %", parameterType.storageClass, GetLocationString(argument));
   assert(!IsRayQueryOrHitObject(pointee), "a % cant be copied, only a variable itself can be passed to a procedure, not a pointer into it. loc: %", TypeName(pointee), GetLocationString(argument));

   storageClass := SpvStorageClass.Function;
   copySSAId := GetNextSSAId(data);
   WriteSingleInstruction(general, .Variable, GetSSAId(data, .{ type = ._Type, _type = GetPointerType(pointee, storageClass) }), copySSAId, storageClass);
   NoteBufferPointerDeclaration(data, copySSAId, GetPointerType(pointee, storageClass));

   valueSSAId := Load(data, function, .{ type = ._Type, _type = pointee }, argumentSSAId, SpvStorageClass.Function);
   Store(data, function, copySSAId, valueSSAId, SpvStorageClass.Function, pointee);

   return copySSAId, .{ copySSAId = copySSAId, addressSSAId = argumentSSAId, type = pointee };
}

//
// two arguments of pointer parameters that point to a local (workgroup...) variable cant point into the same variable:
//    F(*local.a, *local);   F(*local, *local);
// in jai they alias, writing through one changes what the other reads. but a pointer into a variable is a copy that is written back after the call (see GeneratePointerArgument),
// and spirv assumes that the pointer parameters of a function dont alias (they arent decorated Aliased).
//
AssertPointerArgumentsDontAlias :: (data: *CompilationData, cpc: *Code_Procedure_Call, header: *Code_Procedure_Header) {
   roots: [..] *Code_Declaration;
   roots.allocator = temp;
   arguments: [..] *Code_Node;
   arguments.allocator = temp;

   for argument: cpc.arguments_sorted {
      if (!table_contains(*data.pointerParameters, header.arguments[it_index])) continue;

      root := GetPointerArgumentRoot(data, argument);
      for roots {
         assert(root != null && it != null && root != it, "two pointer arguments of % point into the same variable (or it isnt known that they dont), they would alias. spirv doesnt allow it for a pointer to a local or workgroup variable. arguments: %, %", header.name, GetLocationString(arguments[it_index]), GetLocationString(argument));
      }

      array_add(*roots, root);
      array_add(*arguments, argument);
   }
}

// the variable a pointer to a local (workgroup...) variable points into: the root of *local.member[i], or of a pointer parameter, the it of a for * loop...
// null if it isnt known
GetPointerArgumentRoot :: (data: *CompilationData, node: *Code_Node) -> *Code_Declaration {
   node = SkipScopeAccess(node);
   if node.kind == {
      case .UNARY_OPERATOR;
         return GetPointerArgumentRoot(data, (cast(*Code_Unary_Operator) node).subexpression);

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;
         if (cbo.operator_type == #char "." || cbo.operator_type == .ARRAY_SUBSCRIPT) return GetPointerArgumentRoot(data, cbo.left);
         return null;

      case .CAST;
         return GetPointerArgumentRoot(data, (cast(*Code_Cast) node).expression);

      case .IDENT;
         ci := cast(*Code_Ident) node;
         isUsingAccess, usingAccess := table_find(*data.usingAccesses, ci);
         if (isUsingAccess) return GetPointerArgumentRoot(data, usingAccess);

         declaration := ci.resolved_declaration;
         if (declaration == null) return null;

         // the it of a for * loop points into what the loop iterates
         isPointerIterator, loop := table_find(*data.pointerIterators, declaration);
         if (isPointerIterator) return GetPointerArgumentRoot(data, loop.iteration_expression);

         // a pointer parameter of a macro is its argument
         if (IsMacroPointerParameter(declaration)) {
            for < call: data.macroExpansionCalls {
               if (!array_find(call.macro_expansion_block.statements, declaration)) continue;
               index := (cast(*Code_Extract) declaration.expression).index;
               if (index >= call.arguments_sorted.count) return null;
               return GetPointerArgumentRoot(data, call.arguments_sorted[index]);
            }
            return null;
         }

         return declaration;
   }

   return null;
}

// a pointer into a local variable that is given to a procedure is a copy of the value (see GeneratePointerArgument)
PointerArgumentCopy :: struct {
   copySSAId:     SSAId; // 0 if the argument is not copied
   addressSSAId:  SSAId;
   type:          *Type_Info;
}

// spirv only allows a memory object declaration as the pointer argument of a function call: a variable or a pointer parameter, not a pointer into one
//    *local             yes
//    pointerParameter   yes (see BindPointerArguments)
//    *local.member      no
//    it of for *        no
IsMemoryObjectDeclarationArgument :: (data: *CompilationData, argument_: *Code_Node) -> bool {
   argument := SkipScopeAccess(argument_);
   if (argument.kind == .IDENT) return table_contains(*data.pointerParameters, (cast(*Code_Ident) argument).resolved_declaration);
   if (argument.kind != .UNARY_OPERATOR || (cast(*Code_Unary_Operator) argument).operator_type != #char "*") return false;

   subexpression := SkipScopeAccess((cast(*Code_Unary_Operator) argument).subexpression);
   if (subexpression.kind != .IDENT) return false;

   ci := cast(*Code_Ident) subexpression;
   if (table_contains(*data.usingAccesses, ci)) return false; // a member
   if (table_contains(*data.loopBases, ci.resolved_declaration)) return false; // the address of what a for loop iterates
   if (GetBuiltinVariableIndex(GetVariableIdentifier(data, ci)) != -1) return false; // the sample masks are an element of an array (see GenerateIdent)
   return true;
}

// a pointer that cant be stored: a pointer to a local, workgroup, payload... variable
IsNonBufferPointer :: (type: *Type_Info) -> bool {
   return type != null && type.type == TYPE_INFO_POINTER_TAG && (cast(*TypeInfoPointer) type).storageClass != .PhysicalStorageBuffer;
}

// a parameter of a macro is a declaration in the expansion that is initialized with the argument (a Code_Extract)
IsMacroPointerParameter :: (cd: *Code_Declaration) -> bool {
   return cd.type.type == .POINTER && cd.expression != null && cd.expression.kind == .EXTRACT && (cast(*Code_Extract) cd.expression).from == null;
}

IsArrayOfType :: (type: *Type_Info, arrayType: Type_Info_Array.Array_Type) -> bool {
   return type != null && type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == arrayType;
}

// the mesh outputs of the user, the first two parameters of the entry point
IsMeshOutputVariable :: (data: *CompilationData, declaration: *Code_Declaration) -> bool {
   variable: Identifier = .{ type = .Variable, variable.declaration = declaration };
   return IdentifierCompare(variable, data.meshVertexOutVariableIdentifier) ||
          IdentifierCompare(variable, data.meshPrimitiveOutVariableIdentifier);
}

// meshvertices, meshprimitives, meshtriangles...
IsBuiltinMeshOutputVariable :: (declaration: *Code_Declaration) -> bool {
   variable: Identifier = .{ type = .Variable, variable.declaration = declaration };
   return IdentifierCompare(variable, meshVerticesVariableIdentifier) ||
          IdentifierCompare(variable, meshPrimitivesVariableIdentifier) ||
          GetMeshPrimitiveIndicesIndex(variable) != -1;
}

// a parameter of a procedure that is passed by value (see GetFunctionSpirvType), its value is not in memory
IsByValueParameter :: (data: *CompilationData, declaration: *Code_Declaration, type: *Type_Info) -> bool {
   return table_contains(*userFunctionArguments, declaration) && !table_contains(*data.arrayParameters, declaration) && !IsSmallArgument(type);
}

GetDescriptorHeapArrayElementType :: (descriptorType: *Type_Info) -> *Type_Info {
   #if DESCRIPTOR_STRIDE_MODE == .Byte {
      return type_info(u8);
   } else #if DESCRIPTOR_STRIDE_MODE == .DescriptorSize {
      return descriptorType;
   } else {
      #assert(false, "not implemented!");
   }
}

// this function returns the storage class of the variable. not where the storage class of where it points to if it is a pointer
GetVariableStorageClass :: (data: *CompilationData, variable: Identifier) -> SpvStorageClass {
   assert(variable.type == .Variable, "type: %", variable.type);

   isLoopBase, loopBase := table_find(*data.loopBases, variable.variable.declaration);
   if (isLoopBase) return loopBase.storageClass;

   if (GetBuiltinVariableIndex(variable) != -1) {
      return BUILTIN_VARIABLES[GetBuiltinVariableIndex(variable)].storageClass;
   }

   declaration := variable.variable;

   if (IdentifierCompare(variable, meshVerticesVariableIdentifier) || IdentifierCompare(variable, meshPrimitivesVariableIdentifier)) {
      return .Output;
   }

   if (GetMeshPrimitiveIndicesIndex(variable) != -1) {
      return .Output;
   }

   if (IdentifierCompare(variable, meshPipelinePushDataVariableIdentifier)) {
      return .PushConstant;
   }

   if (IdentifierCompare(variable, rtxPipelinePushDataVariableIdentifier)) {
      return .PushConstant;
   }

   if (IdentifierCompare(variable, imageHeapVariableIdentifier)) {
      return .UniformConstant;
   }

   if (IdentifierCompare(variable, samplerHeapVariableIdentifier)) {
      return .UniformConstant;
   }

   if (IdentifierCompare(variable, computePipelinePushDataVariableIdentifier)) {
      return .PushConstant;
   }

   if (IdentifierCompare(variable, data.meshVertexOutVariableIdentifier)) {
      return .Output;
   }

   if (IdentifierCompare(variable, data.meshPrimitiveOutVariableIdentifier)) {
      return .Output;
   }

   if (IdentifierCompare(variable, data.shaderDataPointerVariableIdentifier)) {
      return .Private;
   }

   if (IdentifierCompare(variable, data.fragmentVertexInVariableIdentifier)) {
      return .Input;
   }

   if (IdentifierCompare(variable, data.fragmentPrimitiveInVariableIdentifier)) {
      return .Input;
   }

   if (IsPayloadVariable(declaration.declaration)) {
      return .RayPayloadKHR;
   }

   if (IsIncomingPayloadVariable(declaration.declaration)) {
      return .IncomingRayPayloadKHR;
   }

   if (IsWorkgroupVariable(declaration.declaration)) {
      return .Workgroup;
   }

   if (IsTaskPayloadVariable(declaration.declaration))           return .TaskPayloadWorkgroupEXT;
   if (IsHitAttributeVariable(declaration.declaration))          return .HitAttributeKHR;
   if (IsCallableDataVariable(declaration.declaration))          return .CallableDataKHR;
   if (IsIncomingCallableDataVariable(declaration.declaration))  return .IncomingCallableDataKHR;
   if (IsHitObjectAttributeVariable(declaration.declaration))    return .HitObjectAttributeEXT;

   for data.fragmentOutputIdentifiers {
      if (IdentifierCompare(variable, it)) {
         return .Output;
      }
   }

   isGlobalConstant := table_contains(*globalConstantDeclarations, declaration.declaration);
   if (isGlobalConstant) {
      // they dont really exists.
      // idk. maybe probably this is true for any constant? not just global scope.
      return .Max;
   }

   // user declared variables are always in a function.
   //
   // the note above is true since i do not allow global variables yet. idk what to do when i do allow global variables. maybe qualifiers may come in handy
   //    - apila, 29/05/26
   //
   // i only allow global variables if it is a constant or if it is some allowed stuff like ray payload (which is checked above).
   //       - apila, 11/09/26
   return .Function;
}

GetVariableName :: (variable: Identifier) -> string {
   assert(variable.type == .Variable);
   return variable.variable.declaration.name;
}

// these are the arrays of the mesh shader outputs. they are not in a buffer so they must not have ArrayStride. (see decorationlessArrays)
CreateTypeInfoArrayFixedSize :: (elementType: *Type_Info, arrayCount: int) -> *Type_Info_Array #expand {
   typeInfo := New(Type_Info_Array);
   typeInfo.type = .ARRAY;
   typeInfo.element_type = elementType;
   typeInfo.array_type = .FIXED;
   typeInfo.array_count = arrayCount;

   TableAdd(*decorationlessArrays, typeInfo, typeInfo);
   return typeInfo;
}

GetArrayElementType :: (declaration: *Code_Declaration) -> *Type_Info #expand {
   assert(declaration.type.type == .ARRAY, "type: %", declaration.type.type);
   tip := cast(*Type_Info_Array) declaration.type;
   return tip.element_type;
}

// i need this function because some of the variables, their jai types doesnt match the spirv i want to generate.
// for example meshvertices is declared as an array view but is a fixed size array.
GetVariableTypeIdentifier :: (data: *CompilationData, variable: Identifier) -> Identifier {
   assert(variable.type == .Variable, "variable.type: %", variable.type);

   declaration := variable.variable.declaration;

   if (IdentifierCompare(variable, meshVerticesVariableIdentifier)) {
      elementType := cast(*Type_Info) SpirvIntrinsics.MeshPerVertex;

      typeInfo := CreateTypeInfoArrayFixedSize(elementType, data.maxVertices);
      return .{ type = ._Type, _type = typeInfo };
   }

   if (IdentifierCompare(variable, meshPrimitivesVariableIdentifier)) {
      typeInfo := CreateTypeInfoArrayFixedSize(cast(*Type_Info) SpirvIntrinsics.MeshPerPrimitive, data.maxPrimitives);
      return .{ type = ._Type, _type = typeInfo };
   }

   if (GetMeshPrimitiveIndicesIndex(variable) != -1) {
      typeInfo := CreateTypeInfoArrayFixedSize(GetArrayElementType(declaration), data.maxPrimitives);
      return .{ type = ._Type, _type = typeInfo };
   }

   if (IdentifierCompare(variable, data.meshVertexOutVariableIdentifier)) {
      elementType := GetInterfaceType(GetArrayElementType(declaration));
      typeInfo := CreateTypeInfoArrayFixedSize(elementType, data.maxVertices);
      return .{ type = ._Type, _type = typeInfo };
   }

   if (IdentifierCompare(variable, data.meshPrimitiveOutVariableIdentifier)) {
      elementType := GetInterfaceType(GetArrayElementType(declaration));
      typeInfo := CreateTypeInfoArrayFixedSize(elementType, data.maxPrimitives);
      return .{ type = ._Type, _type = typeInfo };
   }

   if (IdentifierCompare(variable, data.fragmentVertexInVariableIdentifier) || IdentifierCompare(variable, data.fragmentPrimitiveInVariableIdentifier)) {
      return .{ type = ._Type, _type = GetInterfaceType(declaration.type) };
   }

   return .{ type = ._Type, _type = declaration.type };
}

GetPointerTypeIdentifier :: (typeIdentifier: Identifier, storageClass: SpvStorageClass) -> Identifier {
   assert(typeIdentifier.type == ._Type, "type: %", typeIdentifier.type);
   return GetPointerTypeIdentifier(typeIdentifier._type, storageClass);
}

// used to get the result type of OpVariable from jai declared type
GetPointerTypeIdentifier :: (type: *Type_Info, storageClass: SpvStorageClass) -> Identifier {
   pointerTypeInfo := GetPointerType(type, storageClass);
   return .{ type = ._Type, _type = pointerTypeInfo };
}

// used to get the result type of OpVariable from jai declared type
GetPointerType :: (type: *Type_Info, storageClass: SpvStorageClass) -> *Type_Info {
   pointerTypeInfo := New(TypeInfoPointer);
   pointerTypeInfo.pointerTo = type;
   pointerTypeInfo.storageClass = storageClass;

   return pointerTypeInfo;
}

// returns the operations
FlattenAccessTree :: (cbo: *Code_Binary_Operator) -> [] *Code_Binary_Operator {
   // treat "accesses" as a capture variable
   Helper :: (current: *Code_Binary_Operator, accesses: *[..] *Code_Binary_Operator) {
      assert(current.operator_type == #char "." || // member access and pointer access
            current.operator_type == .ARRAY_SUBSCRIPT,
            "operator: %", current.operator_type
      );

      if (current.left.kind == .BINARY_OPERATOR) {
         Helper(xx current.left, accesses);
      }

      array_add(accesses, current);
   }

   accesses: [..] *Code_Binary_Operator;
   Helper(cbo, *accesses);
   return accesses;
}

// it is not always [0].left because of named modules
GetBaseNodeInAccessChain :: (accesses: [] *Code_Binary_Operator) -> *Code_Node {
   for accesses {
      // could have used CompilationData.codeNodeTypes for consistency but meh.
      if (it.left.type.type == .TYPE) continue;

      if (it_index == 0) {
         return xx accesses[0].left;
      }

      return xx accesses[it_index - 1].right;
   }

   assert(false, "no base found. start of the chain: %:%", accesses[0].l0, accesses[0].c0);
   return null;
}

DoProcedureCallBase :: (baseNode: *Code_Procedure_Call, caller := #scope_caller) #expand {
   assert(baseNode.kind == .PROCEDURE_CALL);

   data := caller.data;
   outSpirvType: *Type_Info;
   caller.currentBaseSSAId.* = GenerateInstructions(data, baseNode, null, caller.b, caller.currentFunction, spirvType = *outSpirvType);
   assert(outSpirvType != null);
   caller.currentBaseSpirvType.* = outSpirvType;
}

// structType: the struct (or the decorationless copy of it) that the base and the indices access
DoMemberAccess :: (structType: *Type_Info, right: *Code_Node, indices: *[..] SSAId, literalIndices: *[..] int, caller := #scope_caller) #expand {
   tis := cast(*Type_Info_Struct) GetDecoratedType(structType);
   assert(right.kind == .IDENT, "if you are accessing a struct indexer it is not yet implemented! right.kind: %, struct name: %, loc: %", right.kind, tis.name, right.location);
   ci := cast(*Code_Ident) right;

   // a member of a member that is marked with using is accessed through it, so there can be more than one index
   path := GetMemberPath(tis, ci.name);
   assert(path.count > 0, "not a member of struct! struct: %, member: %", tis.name, ci.name);

   currentType := structType;
   for memberIndex: path {
      currentStruct := cast(*Type_Info_Struct) UnwindVariantsAllTheWay(GetDecoratedType(currentType));
      member := GetMembersAndOverlays(currentStruct)[memberIndex];
      isTag := IsTaggedUnion(currentStruct) && memberIndex == 0;

      parentType := currentType;
      memberType := GetSpirvMemberType(parentType, member);
      currentType = memberType;

      if (IsUnionAddress(caller.currentBaseSSAId.*)) {
         // a member of something that is in a union
         caller.currentBaseSSAId.* = OffsetUnionAddress(caller.data, caller.currentBaseSSAId.*, member.offset_in_bytes);
         caller.currentBaseSpirvType.* = GetPointerType(memberType, (cast(*TypeInfoPointer) caller.currentBaseSpirvType.*).storageClass);
         caller.unionAccess.entered = true;
      } else if (IsVectorPart(caller.currentBaseSSAId.*) || ((member.flags & .OVERLAY) && IsNumericVector(currentStruct))) {
         // v.xy, or a member of it. an #overlay in any other struct is an error, its type is written too (see WriteTypeOrVariableOrConstant)
         EnterVectorPart(caller.data, caller.b, parentType, member, caller.currentBaseSSAId, caller.currentBaseSpirvType, indices, literalIndices);
         caller.unionAccess.entered = true;
      } else if (IsUnion(currentStruct) && !isTag) {
         isCopy := EnterUnion(caller.data, caller.b, parentType, member, caller.currentBaseSSAId, caller.currentBaseSpirvType, indices, literalIndices);
         caller.unionAccess.entered = true;
         if (isCopy) caller.unionAccess.isCopy = true;
      } else if (caller.currentBaseSpirvType.*.type == TYPE_INFO_POINTER_TAG) {
         memberIndexIdentifier: Identifier = .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = memberIndex, bitSize = 32 } };
         memberIndexSSAId := GetSSAId(caller.data, memberIndexIdentifier);
         array_add(indices, memberIndexSSAId);
      } else {
         array_add(literalIndices, memberIndex);
      }
   }
}

// the indices to a member. a member can be in a member that is marked with using (Inner :: struct { a: s32; } Outer :: struct { using inner: Inner; }, outer.a is outer.inner.a).
// empty if there is no such member. the last index can be the one of an #overlay member of a vector like xy (see GetMembersAndOverlays), but r, g, b, a give the index of x, y, z, w.
GetMemberPath :: (tis: *Type_Info_Struct, memberName: string) -> [] int, Type_Info_Struct_Member {
   members := GetMembersAndOverlays(tis);

   for members {
      if (it.name == memberName) {
         path := NewArray(1, int);
         path[0] = it_index;
         if ((it.flags & .OVERLAY) && IsNumericVector(tis)) {
            // r, g, b, a are other names of x, y, z, w
            components := GetOverlayComponents(tis, it);
            if (components.count == 1) path[0] = components[0];
         }
         return path, members[path[0]];
      }
   }

   for members {
      if (!(it.flags & .USING)) continue;
      assert(it.type.type == .STRUCT, "using % in % is not a struct. only using on struct members is supported (a pointer would need to be loaded). loc: %", it.name, tis.name, tis.name);

      innerPath, member := GetMemberPath(cast(*Type_Info_Struct) it.type, memberName);
      if (innerPath.count == 0) continue;
      if (!MemberUsingBringsName(tis, it, memberName)) continue;

      path := NewArray(innerPath.count + 1, int);
      path[0] = it_index;
      memcpy(path.data + 1, innerPath.data, innerPath.count * size_of(int));
      return path, member;
   }

   return .[], .{};
}

// false if the filter of the using leaves the name out: using,except(name) inner: Inner;
MemberUsingBringsName :: (tis: *Type_Info_Struct, member: Type_Info_Struct_Member, name: string) -> bool {
   Find :: (statements: [] *Code_Node, name: string) -> *Code_Using {
      for statements {
         if it.kind == {
            case .USING;
               cu := cast(*Code_Using) it;
               if (cu.expression.kind == .DECLARATION && (cast(*Code_Declaration) cu.expression).name == name) return cu;

            case .IF;
               taken := GetStaticIfTakenBlock(cast(*Code_If) it);
               if (taken == null) continue;
               cu := Find(taken.statements, name);
               if (cu != null) return cu;

            case .DIRECTIVE_INSERT;
               expansion := (cast(*Code_Directive_Insert) it).expansion;
               if (expansion == null) continue;
               cu := Find(ifx expansion.kind == .BLOCK then (cast(*Code_Block) expansion).statements else .[expansion], name);
               if (cu != null) return cu;
         }
      }
      return null;
   }

   cs := GetStructDefinition(tis);
   assert(cs != null, "the definition of struct % is not known, so what using % brings is not known", tis.name, member.name);
   cu := Find(cs.block.statements, member.name);
   assert(cu != null, "the using of member % of % was not found. loc: %", member.name, tis.name, GetLocationString(cs));
   return UsingBringsName(cu, name);
}

// the types the operands of an arithmetic operator are generated as.
// in "vector op scalar" (or "scalar op vector") the scalar is generated as the component type of the vector, so that a literal like the 2 in "v * 2"
// becomes a constant of the right type, and then it can be broadcast. see DoBinaryArithmetic.
GetArithmeticOperandTypes :: (leftType: *Type_Info, rightType: *Type_Info, operatorType: Operator_Type) -> left: *Type_Info, right: *Type_Info {
   if (IsShiftOrRotate(operatorType)) return leftType, rightType;

   leftInfo, leftIsNumeric := GetNumericInfo(leftType);
   rightInfo, rightIsNumeric := GetNumericInfo(rightType);
   if (!leftIsNumeric || !rightIsNumeric) return leftType, rightType;

   if (leftInfo.components > 1 && rightInfo.components == 1)  return leftType, GetNumericType(leftInfo.kind, leftInfo.bitSize, 1);
   if (leftInfo.components == 1 && rightInfo.components > 1)  return GetNumericType(rightInfo.kind, rightInfo.bitSize, 1), rightType;

   return leftType, rightType;
}

// p[x] is *(p + x * size_of(element)).
// "addressOfPointer" is the address where p is stored (a variable or a struct member). returns the address of the element.
IndexPointer :: (data: *CompilationData, b: *BuilderType, addressOfPointer: SSAId, addressOfPointerType: *TypeInfoPointer, indexNode: *Code_Node, currentFunction: *Code_Procedure_Header) -> SSAId {
   assert(addressOfPointerType.pointerTo.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(indexNode));
   pointerType := cast(*TypeInfoPointer) addressOfPointerType.pointerTo;
   assert(pointerType.storageClass == .PhysicalStorageBuffer, "can only index PhysicalStorageBuffer pointers. storageClass: %, loc: %", pointerType.storageClass, GetLocationString(indexNode));

   pointerSSAId := Load(data, b, .{ type = ._Type, _type = pointerType }, addressOfPointer, addressOfPointerType.storageClass);

   // since i set spirvShouldHaveBeenType it is now guranteed that the returned ssa id will be casted to that type no matter what.
   indexSSAId := GenerateInstructions(data, indexNode, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) u64 });

   return OffsetPointer(data, b, pointerSSAId, pointerType, indexSSAId, false, indexNode);
}

//
// p + n, n + p, p - n (and p[n], see IndexPointer) move the address n elements, like jai: n * size_of(element) bytes (a *void moves n bytes).
// the offset is u64. a negative offset is sign extended when it is converted (see DoCast) and the arithmetic wraps around.
// spirv only allows it on buffer memory: the address is converted to an integer and back.
//
OffsetPointer :: (data: *CompilationData, b: *BuilderType, pointerSSAId: SSAId, pointerType: *TypeInfoPointer, offsetSSAId: SSAId, subtract: bool, node: *Code_Node) -> SSAId {
   AssertPointerArithmeticAllowed(pointerType, node);
   u64TypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) u64 });

   strideSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = xx GetPointerArithmeticStride(pointerType), bitSize = 64 } });
   byteOffsetSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .IMul, u64TypeSSAId, byteOffsetSSAId, offsetSSAId, strideSSAId);

   addressSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ConvertPtrToU, u64TypeSSAId, addressSSAId, pointerSSAId);

   resultAddressSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, ifx subtract then SpvOp.ISub else .IAdd, u64TypeSSAId, resultAddressSSAId, addressSSAId, byteOffsetSSAId);

   resultSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ConvertUToPtr, GetSSAId(data, .{ type = ._Type, _type = pointerType }), resultSSAId, resultAddressSSAId);

   return resultSSAId;
}

// p - q is the number of elements between them (s64), like jai
PointerDifference :: (data: *CompilationData, b: *BuilderType, leftSSAId: SSAId, leftType: *TypeInfoPointer, rightSSAId: SSAId, rightType: *TypeInfoPointer, node: *Code_Node) -> SSAId {
   AssertPointerArithmeticAllowed(leftType, node);
   AssertPointerArithmeticAllowed(rightType, node);
   u64TypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) u64 });
   s64TypeSSAId := GetSSAId(data, .{ type = ._Type, _type = cast(*Type_Info) s64 });

   addresses: [2] SSAId;
   for pointerSSAId, pointerIndex: SSAId.[leftSSAId, rightSSAId] {
      addresses[pointerIndex] = GetNextSSAId(data);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ConvertPtrToU, u64TypeSSAId, addresses[pointerIndex], pointerSSAId);
   }

   byteDifferenceSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .ISub, s64TypeSSAId, byteDifferenceSSAId, addresses[0], addresses[1]);

   strideSSAId := GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = GetPointerArithmeticStride(leftType), bitSize = 64 } });
   resultSSAId := GetNextSSAId(data);
   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .SDiv, s64TypeSSAId, resultSSAId, byteDifferenceSSAId, strideSSAId);

   return resultSSAId;
}

AssertPointerArithmeticAllowed :: (pointerType: *TypeInfoPointer, node: *Code_Node) {
   assert(pointerType.storageClass == .PhysicalStorageBuffer, "pointer arithmetic is only allowed on pointers to buffer memory (PhysicalStorageBuffer), spirv doesnt allow it on % memory. loc: %", pointerType.storageClass, GetLocationString(node));
}

// jai lays out arrays with a stride of size_of(element)
GetPointerArithmeticStride :: (pointerType: *TypeInfoPointer) -> s64 {
   if (pointerType.pointerTo.type == .VOID) return 1;
   return pointerType.pointerTo.runtime_size;
}

DoDotsAndArraySubscripts :: (data: *CompilationData, b: *BuilderType, cbo: *Code_Binary_Operator, currentFunction: *Code_Procedure_Header, isLValue: bool, lValueOut: *SSAId = null, spirvType: **Type_Info = null, lValueOutSpirvType: **Type_Info = null) -> SSAId {
   DoAccessChainOrCompositeExtract :: (data: *CompilationData,
                                       b: *BuilderType,
                                       jaiReturnType: *Type_Info,
                                       baseSSAId: SSAId,
                                       indices: *[..] SSAId,
                                       literalIndices: *[..] int,
                                       currentBaseSpirvType: *Type_Info) -> SSAId, spirvType: *Type_Info #expand {
      if (currentBaseSpirvType.type == TYPE_INFO_POINTER_TAG) {
         basePointerType := currentBaseSpirvType.(*TypeInfoPointer);
         basePointerSSAId := baseSSAId;
         if (basePointerType.storageClass == .PhysicalStorageBuffer) basePointerSSAId = GetPointerWithMatrixLayout(data, b, baseSSAId, basePointerType.pointerTo);

         returnTypeIdentifier := GetPointerTypeIdentifier(jaiReturnType, basePointerType.storageClass);
         pointerSSAId := EmitAccessChain(data, b, returnTypeIdentifier, basePointerSSAId, indices.*);
         array_reset(indices);
         return pointerSSAId, xx returnTypeIdentifier._type;
      } else {
         returnTypeIdentifier: Identifier = .{ type = ._Type, _type = jaiReturnType };
         resultSSAId := EmitCompositeExtract(data, b, returnTypeIdentifier, baseSSAId, literalIndices.*, fromVector = IsNumericVector(currentBaseSpirvType));
         array_reset(literalIndices);
         return resultSSAId, xx returnTypeIdentifier._type;
      }
   }

   UnionAccess :: struct {
      entered: bool; // the base became the address of a member of a union (see EnterUnion) or of a part of a vector (see EnterVectorPart), so there can be no indices after a member access
      isCopy:  bool; // the base is a copy of a value
   }

   // treat indices, currentBaseSSAId as capture variables.
   Helper :: (data: *CompilationData, b: *BuilderType, cbo: *Code_Binary_Operator, currentBaseSpirvType: **Type_Info, currentBaseSSAId: *SSAId, indices: *[..] SSAId, literalIndices: *[..] int, lastAccessOperation: **Code_Binary_Operator, unionAccess: *UnionAccess, currentFunction: *Code_Procedure_Header) {
      left := SkipScopeAccess(cbo.left); // caller.x.y is x.y
      leftType := GetNodeType(left);
      leftType = UnwindVariantsAllTheWay(leftType);

      // it.x in a for * loop is array[it_index].x (and the same for a macro parameter that points to a payload, see PointerValue)
      if (left.kind == .IDENT) {
         isPointerValue, pointerValue := table_find(*data.pointerValues, (cast(*Code_Ident) left).resolved_declaration);
         if (isPointerValue) {
            currentBaseSSAId.* = pointerValue.ssaId;
            currentBaseSpirvType.* = pointerValue.spirvType;

            elementType := (cast(*TypeInfoPointer) leftType).pointerTo;
            assert(cbo.operator_type == #char ".", "indexing the it of a for * loop is not supported. loc: %", GetLocationString(cbo));
            elementStruct := elementType;
            if (elementStruct.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) elementStruct = (cast(*TypeInfoDecorationlessCopyOfStruct) elementStruct).copyOf;
            assert(elementStruct.type == .STRUCT, "loc: %", GetLocationString(cbo));
            DoMemberAccess(elementType, cbo.right, indices, literalIndices);

            lastAccessOperation.* = cbo;
            return;
         }
      }

      if left.kind == {
         case .BINARY_OPERATOR; {
            cboLeft := cast(*Code_Binary_Operator) left;
            if (cboLeft.operator_type == #char "." || // member access and pointer access
                cboLeft.operator_type == .ARRAY_SUBSCRIPT) {
               Helper(data, b, cboLeft, currentBaseSpirvType, currentBaseSSAId, indices, literalIndices, lastAccessOperation, unionAccess, currentFunction);
            } else {
               // any other operator, (p + 1).x for example. its value is put in a variable like the other expressions below
               currentBaseSSAId.*, currentBaseSpirvType.* = MaterializeValue(data, b, left, currentFunction);
            }
         }

         // reached to the base
         case .IDENT; {
            baseNode: *Code_Node;
            if (leftType.type == .TYPE) {
               // named module
               baseNode = cbo.right;
            } else {
               baseNode = left;
            }

            if baseNode.kind == {
               case .IDENT; {
                  baseType := GetNodeType(baseNode);
                  ciBase := cast(*Code_Ident) baseNode;

                  // a member reached through using is an access itself (see GetUsingAccess)
                  isUsingAccess, usingAccess := table_find(*data.usingAccesses, ciBase);
                  isLoopBase, loopBase := table_find(*data.loopBases, ciBase.resolved_declaration);
                  if (isLoopBase) {
                     // the array a for loop iterates (see LoopBase)
                     currentBaseSSAId.* = loopBase.addressSSAId;
                     currentBaseSpirvType.* = GetPointerType(baseType, loopBase.storageClass);
                  } else if (isUsingAccess) {
                     Helper(data, b, usingAccess, currentBaseSpirvType, currentBaseSSAId, indices, literalIndices, lastAccessOperation, unionAccess, currentFunction);
                  } else if (ciBase.resolved_declaration.flags & .IS_CONSTANT) {
                     // a constant (a lookup table TABLE :: s32.[...]) doesnt exist in memory. it is put in a variable so it can be indexed
                     currentBaseSSAId.*, currentBaseSpirvType.* = MaterializeValue(data, b, baseNode, currentFunction);
                  } else if (IsByValueParameter(data, ciBase.resolved_declaration, baseType)) {
                     // a parameter that is passed by value (see GetFunctionSpirvType) is not in memory, its members are extracted
                     currentBaseSSAId.* = GenerateInstructions(data, baseNode, null, b, currentFunction);
                     currentBaseSpirvType.* = baseType;
                  } else {
                     baseIdentifier := GetVariableIdentifier(data, ciBase);
                     currentBaseSSAId.* = GetSSAId(data, baseIdentifier);

                     baseSpirvType := New(TypeInfoPointer);
                     baseSpirvType.storageClass = GetVariableStorageClass(data, baseIdentifier);
                     baseSpirvType.pointerTo = baseType;
                     currentBaseSpirvType.* = baseSpirvType;
                  }
               }

               case .PROCEDURE_CALL; {
                  DoProcedureCallBase(xx baseNode);
               }

               case; assert(false);
            }
         }

         // reached to the base
         case .PROCEDURE_CALL; {
            DoProcedureCallBase(xx left);
         }

         // p.*.x, the pointer is the base
         case .UNARY_OPERATOR; {
            cuo := cast(*Code_Unary_Operator) left;
            if (cuo.operator_type == .POSTFIX_DEREFERENCE || cuo.operator_type == .POINTER_DEREFERENCE) {
               pointerSpirvType: *Type_Info;
               currentBaseSSAId.* = GenerateInstructions(data, cuo.subexpression, null, b, currentFunction, spirvType = *pointerSpirvType);
               assert(pointerSpirvType != null && pointerSpirvType.type == TYPE_INFO_POINTER_TAG, "loc: %", GetLocationString(cuo));
               currentBaseSpirvType.* = pointerSpirvType;
            } else {
               currentBaseSSAId.*, currentBaseSpirvType.* = MaterializeValue(data, b, left, currentFunction);
            }
         }

         // any other expression (a literal, a cast, ifx...). its value is put in a variable
         case; {
            currentBaseSSAId.*, currentBaseSpirvType.* = MaterializeValue(data, b, left, currentFunction);
         }
      }

      if leftType.type == {
         case TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG; {
            DoMemberAccess(leftType, cbo.right, indices, literalIndices);
         }

         case .STRUCT; {
            DoMemberAccess(leftType, cbo.right, indices, literalIndices);
         }

         case .ARRAY; {
            tia := cast(*Type_Info_Array) leftType;

            if tia.array_type == {
               case .FIXED; {
                  if (IsUnionAddress(currentBaseSSAId.*)) {
                     currentBaseSSAId.* = IndexUnionAddress(data, b, currentBaseSSAId.*, cbo.right, tia.element_type.runtime_size, currentFunction);
                     currentBaseSpirvType.* = GetPointerType(tia.element_type, (cast(*TypeInfoPointer) currentBaseSpirvType.*).storageClass);
                  } else if (currentBaseSpirvType.*.type == TYPE_INFO_POINTER_TAG) {
                     indexSSAId := GenerateInstructions(data, cbo.right, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) s32 });
                     array_add(indices, indexSSAId);
                  } else if (cbo.right.kind == .LITERAL) {
                     // here i am cheating a lil bit. i actually dont need the ssa id i need to integer value.
                     // so i am just using the existing function. maybe i should have just created a function and call it in the .LITERAL case of GenerateInstructions
                     // as well as here.
                     //       - apila, 29/05/26
                     literalIdentifier: Identifier;
                     _ := GenerateInstructions(data, cbo.right, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) s32 }, identifierOut = *literalIdentifier);
                     assert(literalIdentifier.type == .IntLiteral);

                     index := literalIdentifier.intLiteral.value._s64;
                     array_add(literalIndices, index);
                  } else {
                     // a value (a by-value parameter, a returned array) can only be indexed by literals with OpCompositeExtract.
                     // the array is put in a variable so it can be indexed at runtime
                     arraySSAId := currentBaseSSAId.*;
                     arraySpirvType := currentBaseSpirvType.*;
                     if (literalIndices.count > 0) {
                        arraySSAId = EmitCompositeExtract(data, b, .{ type = ._Type, _type = leftType }, arraySSAId, literalIndices.*);
                        arraySpirvType = leftType;
                        array_reset(literalIndices);
                     }

                     variableType := GetFunctionStorageClassType(leftType);
                     arraySSAId = ConvertValue(data, b, arraySSAId, arraySpirvType, variableType, cbo);
                     arrayPointerType := GetPointerType(variableType, .Function);
                     variableSSAId := GetNextSSAId(data);
                     WriteSingleInstruction(data.generalBuilder, .Variable, GetSSAId(data, .{ type = ._Type, _type = arrayPointerType }), variableSSAId, SpvStorageClass.Function);
                     NoteBufferPointerDeclaration(data, variableSSAId, arrayPointerType);
                     WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Store, variableSSAId, arraySSAId);
                     currentBaseSSAId.* = variableSSAId;
                     currentBaseSpirvType.* = arrayPointerType;

                     indexSSAId := GenerateInstructions(data, cbo.right, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) s32 });
                     array_add(indices, indexSSAId);
                  }
               }

               case .VIEW; {
                  if cbo.operator_type == {
                     case .ARRAY_SUBSCRIPT; {
                        defer unionAccess.isCopy = false; // what the view points to is not a copy

                        // array view is a syntactic sugar for Array_View_64.
                        //    array[x]
                        //    (array.data + x).*
                        // i dont use Array_View_64. what i mean is when i see an array view in WriteTypeOrVariableOrConstant() i create a struct for it using the element type
                        // the struct layout is the same tho. first member is count, the second is data pointer (but typed). i colud have done it so that data pointer is of type *u8 always
                        // but then i need to DoCast() idk. idk maybe. idk man.
                        //          - apila, 23/09/26
                        dataType := New(TypeInfoPointer);
                        dataType.storageClass = .PhysicalStorageBuffer; // Clueeeee
                        dataType.pointerTo = tia.element_type;

                        if (IsUnionAddress(currentBaseSSAId.*)) {
                           dataPointerType := cast(*TypeInfoPointer) GetPointerType(dataType, (cast(*TypeInfoPointer) currentBaseSpirvType.*).storageClass);
                           dataAddressSSAId := OffsetUnionAddress(data, currentBaseSSAId.*, type_info(Array_View_64).members[ARRAY_VIEW_DATA_FIELD_INDEX].offset_in_bytes);
                           currentBaseSSAId.* = IndexPointer(data, b, dataAddressSSAId, dataPointerType, cbo.right, currentFunction);
                           currentBaseSpirvType.* = dataType;
                        } else if (currentBaseSpirvType.*.type == TYPE_INFO_POINTER_TAG) {
                           dataIndexIdentifier: Identifier = .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = ARRAY_VIEW_DATA_FIELD_INDEX, bitSize = 32 } };
                           dataIndexSSAId := GetSSAId(data, dataIndexIdentifier);
                           array_add(indices, dataIndexSSAId);

                           pointerSSAId, _pointerSpirvType := DoAccessChainOrCompositeExtract(data, b, dataType, currentBaseSSAId.*, indices, literalIndices, currentBaseSpirvType.*);
                           assert(_pointerSpirvType.type == TYPE_INFO_POINTER_TAG);
                           pointerSpirvType := _pointerSpirvType.(*TypeInfoPointer);

                           // pointerSSAId is the address of the data field
                           currentBaseSSAId.* = IndexPointer(data, b, pointerSSAId, pointerSpirvType, cbo.right, currentFunction);
                           currentBaseSpirvType.* = pointerSpirvType.pointerTo;
                        } else {
                           // the view is a value (a parameter that is passed by value, see GetFunctionSpirvType), its data field is extracted
                           array_add(literalIndices, ARRAY_VIEW_DATA_FIELD_INDEX);
                           dataSSAId, _ := DoAccessChainOrCompositeExtract(data, b, dataType, currentBaseSSAId.*, indices, literalIndices, currentBaseSpirvType.*);

                           indexSSAId := GenerateInstructions(data, cbo.right, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) u64 });
                           currentBaseSSAId.* = OffsetPointer(data, b, dataSSAId, dataType, indexSSAId, false, cbo.right);
                           currentBaseSpirvType.* = dataType;
                        }
                     }

                     case #char "."; {
                        // this is just member access
                        // array.data or array.count

                        tis := GetArrayViewTypeInfo(tia.element_type);
                        DoMemberAccess(tis, cbo.right, indices, literalIndices);
                     }

                     case; assert(false);
                  }
               }

               case .RESIZABLE; {
                  assert(false, "not supported");
               }

               case; assert(false, "should have been unreachable. array type: %", tia.array_type);
            }
         }

         case TYPE_INFO_POINTER_TAG; {
            tip := cast(*TypeInfoPointer) leftType;

            // c style:
            // a.b.c.p->x
            // (*a.b.c.p).x
            //
            // p[x]
            // *(p + x)

            // the pointer is a value when the base is a value (a parameter that is passed by value, see GetFunctionSpirvType) or a returned pointer.
            // otherwise the base is in memory and pointerSSAId below is the address where the pointer is stored
            isPointerValue := currentBaseSpirvType.*.type != TYPE_INFO_POINTER_TAG || left.kind == .PROCEDURE_CALL;
            unionAccess.isCopy = false; // what it points to is not a copy

            pointerSpirvType: *TypeInfoPointer;
            pointerSSAId: SSAId;
            if (indices.count > 0 || literalIndices.count > 0) {
               _pointerSpirvType: *Type_Info;
               pointerSSAId, _pointerSpirvType = DoAccessChainOrCompositeExtract(data, b, leftType, currentBaseSSAId.*, indices, literalIndices, currentBaseSpirvType.*);

               assert(_pointerSpirvType.type == TYPE_INFO_POINTER_TAG);
               pointerSpirvType = xx _pointerSpirvType;
            } else {
               pointerSSAId = currentBaseSSAId.*;

               assert(currentBaseSpirvType.*.type == TYPE_INFO_POINTER_TAG);
               pointerSpirvType = xx currentBaseSpirvType.*;
            }

            if (isPointerValue) {
               // pointerSSAId is the pointer itself, there is nothing to load
               if cbo.operator_type == {
                  case #char "."; {
                     currentBaseSSAId.* = pointerSSAId;
                  }

                  case .ARRAY_SUBSCRIPT; {
                     indexSSAId := GenerateInstructions(data, cbo.right, null, b, currentFunction, .{ spirvShouldHaveBeenType = cast(*Type_Info) u64 });
                     currentBaseSSAId.* = OffsetPointer(data, b, pointerSSAId, pointerSpirvType, indexSSAId, false, cbo.right);
                  }

                  case; assert(false);
               }

               currentBaseSpirvType.* = pointerSpirvType;
            } else {
               loadFromSpirvType: *TypeInfoPointer;
               loadFromSpirvType = pointerSpirvType;

               // pointerSSAId is the address where the pointer is stored
               if cbo.operator_type == {
                  case #char "."; {
                     loadedTypeIdentifier: Identifier = .{ type = ._Type, _type = loadFromSpirvType.pointerTo };
                     currentBaseSSAId.* = Load(data, b, loadedTypeIdentifier, pointerSSAId, loadFromSpirvType.storageClass);
                  }

                  case .ARRAY_SUBSCRIPT; {
                     currentBaseSSAId.* = IndexPointer(data, b, pointerSSAId, loadFromSpirvType, cbo.right, currentFunction);
                  }

                  case; assert(false);
               }

               currentBaseSpirvType.* = loadFromSpirvType.pointerTo;
            }

            if (cbo.operator_type == #char ".") {
               assert(tip.pointerTo.type == .STRUCT, "type: %", tip.pointerTo.type);
               DoMemberAccess(tip.pointerTo, cbo.right, indices, literalIndices);
            }
         }

         case; assert(false);
      }

      // when all Helper functions exit lastAccessOperation will point to the last Code_Binary_Operator
      // because of the order of traversel
      lastAccessOperation.* = cbo;
   }

   currentBaseSpirvType: *Type_Info;
   currentBaseSSAId: SSAId;
   indices: [..] SSAId;
   literalIndices: [..] int;
   lastAccessOperation: *Code_Binary_Operator;
   unionAccess: UnionAccess;
   Helper(data, b, cbo, *currentBaseSpirvType, *currentBaseSSAId, *indices, *literalIndices, *lastAccessOperation, *unionAccess, currentFunction);
   assert(currentBaseSpirvType != null);
   assert(currentBaseSSAId != 0);
   assert(lastAccessOperation != null);

   lastAccessOperationJaiType := GetNodeType(lastAccessOperation);
   jaiReturnType := lastAccessOperationJaiType;

   // left overs
   lastAccessChainResultSpirvType: *Type_Info;
   lastAccessChainResultSSAId: SSAId;
   if (indices.count > 0 || literalIndices.count > 0) {
      // indexes were left over. last operation cant be pointer indexing
      leftType := GetNodeType(lastAccessOperation.left);
      assert(!(lastAccessOperation.operator_type == .ARRAY_SUBSCRIPT && leftType.type == TYPE_INFO_POINTER_TAG));

      lastAccessChainResultSSAId, lastAccessChainResultSpirvType = DoAccessChainOrCompositeExtract(data, b, jaiReturnType, currentBaseSSAId, *indices, *literalIndices, currentBaseSpirvType);
   } else if (unionAccess.entered || IsUnionAddress(currentBaseSSAId)) {
      lastAccessChainResultSSAId = currentBaseSSAId;
      lastAccessChainResultSpirvType = currentBaseSpirvType;
   } else {
      // no indices were left over. meaning that the last operation was a pointer indexing or an array view
      // ...p[index]
      leftType := GetNodeType(lastAccessOperation.left);
      assert(lastAccessOperation.operator_type == .ARRAY_SUBSCRIPT, "loc: %", GetLocationString(lastAccessOperation));
      assert((leftType.type == TYPE_INFO_POINTER_TAG) ||
             (leftType.type == .ARRAY && leftType.(*Type_Info_Array).array_type == .VIEW)
      );

      lastAccessChainResultSSAId = currentBaseSSAId;
      lastAccessChainResultSpirvType = currentBaseSpirvType;
   }

   if (isLValue) {
      assert(currentBaseSpirvType.type == TYPE_INFO_POINTER_TAG && !unionAccess.isCopy, "not an lvalue. loc: %", GetLocationString(cbo));

      if (spirvType != null) spirvType.* = lastAccessChainResultSpirvType;
      return lastAccessChainResultSSAId;
   }

   // OpCompositeExtract case.
   // you get the rvalue without the OpLoad.
   // it also means it cant be an lvalue
   //       - apila, 06/06/26
   if (currentBaseSpirvType.type != TYPE_INFO_POINTER_TAG) {
      assert(!isLValue);

      if (spirvType != null) spirvType.* = lastAccessChainResultSpirvType;
      return lastAccessChainResultSSAId;
   }

   if (lValueOutSpirvType != null) lValueOutSpirvType.* = lastAccessChainResultSpirvType;
   if (lValueOut != null) lValueOut.* = lastAccessChainResultSSAId;

   assert(lastAccessChainResultSpirvType.type == TYPE_INFO_POINTER_TAG, "type: %, loc: %", lastAccessChainResultSpirvType.*, GetLocationString(lastAccessOperation));
   tip := cast(*TypeInfoPointer) lastAccessChainResultSpirvType;

   loadedTypeIdentifier: Identifier = .{ type = ._Type, _type = tip.pointerTo };
   dereferencedSSAId := Load(data, b, loadedTypeIdentifier, lastAccessChainResultSSAId, tip.storageClass);

   if (spirvType != null) spirvType.* = loadedTypeIdentifier._type;
   return dereferencedSSAId;
}

// whether the expression has an address (a variable, a member, an element, x.*), see LoopBase
IsLValueExpression :: (data: *CompilationData, node: *Code_Node) -> bool {
   if (IsScopeAccess(node)) return IsLValueExpression(data, SkipScopeAccess(node));
   if node.kind == {
      case .IDENT;
         ci := cast(*Code_Ident) node;
         isUsingAccess, usingAccess := table_find(*data.usingAccesses, ci);
         if (isUsingAccess) return IsLValueExpression(data, usingAccess);
         if (table_contains(*data.loopBases, ci.resolved_declaration)) return true;
         if (table_contains(*data.pointerValues, ci.resolved_declaration) || table_contains(*data.pointerIterators, ci.resolved_declaration)) return false;
         if (IsByValueParameter(data, ci.resolved_declaration, GetNodeType(ci))) return false; // passed by value (see GetFunctionSpirvType)
         return ci.resolved_declaration != null && !(ci.resolved_declaration.flags & .IS_CONSTANT);

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;
         if (cbo.operator_type != #char "." && cbo.operator_type != .ARRAY_SUBSCRIPT) return false;
         if (cbo.left.type != null && cbo.left.type.type == .TYPE) return false; // E.A, Module.x
         _, isConstant := EvaluateConstant(data, node);
         if (isConstant) return false;

         leftType := UnwindVariantsAllTheWay(GetNodeType(cbo.left));
         if (leftType.type == TYPE_INFO_POINTER_TAG) return true;
         if (leftType.type == .ARRAY && (cast(*Type_Info_Array) leftType).array_type == .VIEW && cbo.operator_type == .ARRAY_SUBSCRIPT) return true;
         return IsLValueExpression(data, cbo.left);

      case .UNARY_OPERATOR;
         cuo := cast(*Code_Unary_Operator) node;
         return cuo.operator_type == .POSTFIX_DEREFERENCE || cuo.operator_type == .POINTER_DEREFERENCE;

      case .DIRECTIVE_INSERT;
         return IsLValueExpression(data, (cast(*Code_Directive_Insert) node).expansion);
   }

   return false;
}

// the cpu backend of jai reads the bound of a range again in every iteration if it is a local variable (for 0..n), otherwise it is evaluated once (n - 1, s.n, a global...)
IsRereadRangeBound :: (data: *CompilationData, node_: *Code_Node) -> bool {
   node := SkipScopeAccess(node_); // 0..caller.n is 0..n
   if (node.kind != .IDENT) return false;
   ci := cast(*Code_Ident) node;
   if (table_contains(*data.usingAccesses, ci)) return false;

   declaration := ci.resolved_declaration;
   return declaration != null && !(declaration.flags & (.IS_CONSTANT | .IS_GLOBAL)) && !IsModuleGlobalVariable(declaration); // the members of spirvIntrinsics are globals
}

// the storage class of the memory an lvalue (a variable, a member, an element...) is in
GetLValueStorageClass :: (data: *CompilationData, node: *Code_Node) -> SpvStorageClass {
   if (IsScopeAccess(node)) return GetLValueStorageClass(data, SkipScopeAccess(node));
   if node.kind == {
      case .IDENT;
         ci := cast(*Code_Ident) node;
         isUsingAccess, usingAccess := table_find(*data.usingAccesses, ci);
         if (isUsingAccess) return GetLValueStorageClass(data, usingAccess);
         return GetVariableStorageClass(data, GetVariableIdentifier(data, ci));

      case .BINARY_OPERATOR;
         cbo := cast(*Code_Binary_Operator) node;
         leftType := UnwindVariantsAllTheWay(GetNodeType(cbo.left));

         // through a pointer, or the elements of an array view (they are pointed to by the data member)
         if (leftType.type == TYPE_INFO_POINTER_TAG) return (cast(*TypeInfoPointer) leftType).storageClass;
         if (leftType.type == .ARRAY && (cast(*Type_Info_Array) leftType).array_type == .VIEW && cbo.operator_type == .ARRAY_SUBSCRIPT) return .PhysicalStorageBuffer;

         return GetLValueStorageClass(data, cbo.left);

      case .UNARY_OPERATOR;
         cuo := cast(*Code_Unary_Operator) node;
         subexpressionType := GetNodeType(cuo.subexpression);
         if ((cuo.operator_type == .POSTFIX_DEREFERENCE || cuo.operator_type == .POINTER_DEREFERENCE) && subexpressionType.type == TYPE_INFO_POINTER_TAG) {
            return (cast(*TypeInfoPointer) subexpressionType).storageClass;
         }
   }

   assert(false, "not an lvalue. loc: %", GetLocationString(node));
   return .Function;
}

// puts the value of an expression in a new Function variable, for accessing its members or elements (a value can only be indexed by constants with OpCompositeExtract).
// returns the variable and its type (a pointer)
MaterializeValue :: (data: *CompilationData, b: *BuilderType, node: *Code_Node, currentFunction: *Code_Procedure_Header) -> SSAId, *Type_Info {
   valueType := GetFunctionStorageClassType(GetNodeType(node));
   valueSSAId := GenerateInstructions(data, node, null, b, currentFunction, .{ spirvShouldHaveBeenType = valueType });

   storageClass := SpvStorageClass.Function;
   pointerType := GetPointerType(valueType, storageClass);
   variableSSAId := GetNextSSAId(data);
   WriteSingleInstruction(data.generalBuilder, .Variable, GetSSAId(data, .{ type = ._Type, _type = pointerType }), variableSSAId, storageClass);
   NoteBufferPointerDeclaration(data, variableSSAId, pointerType);
   Store(data, b, variableSSAId, valueSSAId, storageClass, valueType);

   return variableSSAId, pointerType;
}

// fromVector: the base is a vector and not a struct or an array. a bool in a vector is a bool, in a struct it is a u8 (see GetMemoryType)
EmitCompositeExtract :: (data: *CompilationData, b: *BuilderType, returnTypeIdentifier: Identifier, baseSSAId: SSAId, indices: [] int, fromVector := false) -> SSAId {
   resultSSAId := GetNextSSAId(data);
   operands: [..] Any;

   isBoolInMemory := !fromVector && IsBoolOrBoolVector(returnTypeIdentifier._type);
   elementTypeIdentifier := returnTypeIdentifier;
   if (isBoolInMemory) elementTypeIdentifier._type = GetMemoryType(returnTypeIdentifier._type);

   array_add(*operands, GetSSAId(data, elementTypeIdentifier));
   array_add(*operands, resultSSAId);
   array_add(*operands, baseSSAId);

   for indices {
      array_add(*operands, ac(it));
   }

   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .CompositeExtract, .. operands);
   if (isBoolInMemory) return ConvertBoolFromMemory(data, b, resultSSAId, returnTypeIdentifier._type);
   return resultSSAId;
}

// a struct or an array from its members. not for vectors
EmitStructOrArray :: (data: *CompilationData, b: *BuilderType, type: *Type_Info, values: [] SSAId, valueTypes: [] *Type_Info) -> SSAId {
   assert(values.count == valueTypes.count && !IsNumericVector(type));
   members := NewArray(values.count, SSAId,, temp);
   for values  members[it_index] = ConvertBoolToMemory(data, b, it, valueTypes[it_index]);
   return EmitValue(data, b, .CompositeConstruct, type, ..members);
}

EmitAccessChain :: (data: *CompilationData, b: *BuilderType, returnTypeIdentifier: Identifier, baseSSAId: SSAId, indices: [] SSAId) -> SSAId {
   resultSSAId := GetNextSSAId(data);

   operands: [..] Any;
   array_add(*operands, GetSSAId(data, returnTypeIdentifier));
   array_add(*operands, resultSSAId);
   array_add(*operands, baseSSAId);

   for indices {
      array_add(*operands, ac(it));
   }

   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .AccessChain, .. operands);

   // the matrix is in a struct, or in something that is accessed with a pointer from GetPointerWithMatrixLayout
   resultType := cast(*TypeInfoPointer) returnTypeIdentifier._type;
   if (resultType.storageClass == .PhysicalStorageBuffer && IsMatrixOrArrayOfMatrices(resultType.pointerTo)) table_set(*data.matrixPointersWithLayout, resultSSAId, true);

   return resultSSAId;
}

ArrayReverse :: (array: [] $T) {
   if (array.count <= 1) return;

   for 0..array.count / 2 - 1 {
      indexFromStart := it;
      indexFromEnd := array.count - 1 - indexFromStart;

      swap(*array[indexFromStart], *array[indexFromEnd]);
   }
}

// the struct a declaration is a member of. null if it is not a member of a struct
GetStructOfMemberDeclaration :: (declaration: *Code_Declaration) -> *Type_Info_Struct {
   if (memberDeclarationStructs.count == 0) {
      for cs, tis: structDefinitions {
         // the members of the block are also the ones that are there because of using, they belong to the struct that declares them
         for GetMembersAndOverlays(tis) {
            declaration := GetMemberDeclaration(cs, it.name);
            if (declaration != null) table_set(*memberDeclarationStructs, declaration, tis);
         }
      }
   }

   found, tis := table_find(*memberDeclarationStructs, declaration);
   return ifx found then tis else null;
}

memberDeclarationStructs: Table(*Code_Declaration, *Type_Info_Struct);

//
// using x; brings the members of x in scope. the compiler resolves an identifier to the declaration of the member, but it doesnt say through which using.
// the innermost using in scope that brings the declaration is the one (two usings that bring the same name are an error in jai).
// the identifier is then generated as x.member.
// using on parameters is not supported, the compiler doesnt mark the parameters that are using.
//
GetUsingAccess :: (data: *CompilationData, ident: *Code_Ident, memberOf: *Type_Info_Struct) -> *Code_Binary_Operator {
   for < using_: data.usingStack {
      baseType := GetNodeType(using_.base);
      if (baseType.type == TYPE_INFO_POINTER_TAG) baseType = (cast(*TypeInfoPointer) baseType).pointerTo;
      if (baseType.type == TYPE_INFO_DECORATIONLESS_COPY_OF_STRUCT_TAG) baseType = (cast(*TypeInfoDecorationlessCopyOfStruct) baseType).copyOf;
      if (baseType.type != .STRUCT) continue;

      if (GetDeclarationOfMember(cast(*Type_Info_Struct) baseType, ident.name) != ident.resolved_declaration) continue;
      if (!UsingBringsName(using_.node, ident.name)) continue;

      right := New(Code_Ident);
      right.* = ident.*;

      access := New(Code_Binary_Operator);
      access.base = ident.base;
      access.kind = .BINARY_OPERATOR;
      access.type = ident.type;
      access.operator_type = #char ".";
      access.left = using_.base;
      access.right = right;
      return access;
   }

   assert(false, "% is a member of % that is in scope because of using, but it is not a using statement in the shader. using on parameters is not supported because the jai compiler doesnt mark the parameters that are using. loc: %", ident.name, memberOf.name, GetLocationString(ident));
   return null;
}

// the declaration that x.name is, for an x of this struct. it can be in a member that is marked with using
GetDeclarationOfMember :: (tis: *Type_Info_Struct, name: string) -> *Code_Declaration {
   path := GetMemberPath(tis, name);
   if (path.count == 0) return null;

   owner := tis;
   for 0..path.count - 2  owner = cast(*Type_Info_Struct) GetStructMembers(owner)[path[it]].type;
   cs := GetStructDefinition(owner);
   return ifx cs != null then GetMemberDeclaration(cs, name) else null;
}

// using,only(a, b) and using,except(a, b)
UsingBringsName :: (cu: *Code_Using, name: string) -> bool {
   if cu.filter_type == {
      case .NONE;    return true;
      case .ONLY;    return array_find(GetUsingFilterNames(cu), name);
      case .EXCEPT;  return !array_find(GetUsingFilterNames(cu), name);
   }

   assert(false, "using,map is not supported. loc: %", GetLocationString(cu));
   return false;
}

GetUsingFilterNames :: (cu: *Code_Using) -> [] string {
   node := cu.filter_expression;
   while true {
      if node.kind == {
         case .CAST;
            node = (cast(*Code_Cast) node).expression; // [N] string to [] string
            continue;

         case .IDENT;
            declaration := (cast(*Code_Ident) node).resolved_declaration;
            if (declaration != null && (declaration.flags & .IS_CONSTANT) && declaration.expression != null) {
               node = declaration.expression;
               continue;
            }
      }
      break;
   }

   literal := cast(*Code_Literal) node;
   assert(node.kind == .LITERAL && literal.value_type == .ARRAY, "the names of a using have to be written in it (using,except(a, b)) or be a constant array of strings, what a #run gives is not known. loc: %", GetLocationString(cu));

   names := NewArray(literal.array_literal_info.array_members.count, string);
   for literal.array_literal_info.array_members {
      name := cast(*Code_Literal) it;
      assert(it.kind == .LITERAL && name.value_type == .STRING, "the names of a using have to be string literals. loc: %", GetLocationString(cu));
      names[it_index] = name._string;
   }
   return names;
}

//
// unions
//
// spirv has no unions, and the members of a struct cant overlap. a union becomes a struct of its tag (if it has one) and an array of unsigned integers, its storage:
//    Shape :: union kind: Kind { .Circle ,, radius: f32; .Box ,, half: f32x2; }     ->     struct { kind: Kind; storage: [2] u32; }
// the storage covers everything after the tag. its integers (units) are as big as the smallest scalar in the members, so a store to a member never touches the bytes around it.
// the tag is an ordinary member. the other members are accessed depending on where the union is:
//    - in buffer memory (PhysicalStorageBuffer) the address of the unit the member starts at is cast to a pointer to the member. it is a pointer like any other (see EnterUnion).
//    - everywhere else (local variables, payloads, workgroup variables...) spirv doesnt allow casting pointers. the member is loaded and stored unit by unit (see UnionAddress).
//
UnionLayout :: struct {
   hasTag:        bool;
   offset:        s64; // of the storage in the union, in bytes
   unit:          s64; // the size of an integer of the storage, in bytes
   count:         s64; // the number of integers. 0 if the union has nothing but a tag, then it has no storage
   spirvMembers:  [] Type_Info_Struct_Member; // the members of the spirv struct
}

unionLayouts: Table(*Type_Info_Struct, UnionLayout);

IsUnion :: (type: *Type_Info) -> bool {
   return type.type == .STRUCT && ((cast(*Type_Info_Struct) type).textual_flags & .UNION) != 0;
}

IsTaggedUnion :: (type: *Type_Info) -> bool {
   return IsUnion(type) && ((cast(*Type_Info_Struct) type).textual_flags & .UNION_IS_TAGGED) != 0;
}

GetUnionLayout :: (tis: *Type_Info_Struct) -> UnionLayout {
   found, existing := table_find(*unionLayouts, tis);
   if (found) return existing;

   assert(IsUnion(tis));
   members := GetStructMembers(tis);

   layout: UnionLayout;
   layout.hasTag = IsTaggedUnion(tis); // the tag is always the first member
   if (layout.hasTag) {
      tagType := UnwindEnum(UnwindVariantsAllTheWay(members[0].type));
      assert(tagType.type == .INTEGER, "the tag of union % is not an integer or an enum. a Type doesnt exist in a shader", tis.name);
   }

   spirvMembers: [..] Type_Info_Struct_Member;
   if (layout.hasTag) array_add(*spirvMembers, members[0]);

   layout.offset = tis.runtime_size;
   layout.unit = 8;
   for members {
      if (layout.hasTag && it_index == 0) continue;
      layout.offset = min(layout.offset, it.offset_in_bytes);
      layout.unit = min(layout.unit, GetSmallestScalarSize(it.type));
   }

   size := tis.runtime_size - layout.offset;
   if (size > 0) {
      assert(layout.offset % layout.unit == 0 && size % layout.unit == 0, "the members of union % are not aligned to their scalars (#no_padding?), this is not supported", tis.name);
      layout.count = size / layout.unit;

      storageType := New(Type_Info_Array);
      storageType.type = .ARRAY;
      storageType.runtime_size = size;
      storageType.array_type = .FIXED;
      storageType.array_count = layout.count;
      storageType.element_type = GetUnsignedType(layout.unit);

      storage: Type_Info_Struct_Member;
      storage.name = "__storage__";
      storage.type = storageType;
      storage.offset_in_bytes = layout.offset;
      array_add(*spirvMembers, storage);
   }

   layout.spirvMembers = spirvMembers;
   table_add(*unionLayouts, tis, layout);
   return layout;
}

// the members of the spirv struct. they are the members of the jai struct (see GetStructMembers), except for a union
GetSpirvStructMembers :: (tis: *Type_Info_Struct) -> [] Type_Info_Struct_Member {
   if (IsUnion(tis)) return GetUnionLayout(tis).spirvMembers;
   return GetStructMembers(tis);
}

// size: in bytes
GetUnsignedType :: (size: s64, components := 1) -> *Type_Info {
   return GetNumericType(.Unsigned, size * 8, components);
}

GetSmallestScalarSize :: (type_: *Type_Info) -> s64 {
   type := UnwindEnum(UnwindVariantsAllTheWay(type_));

   if type.type == {
      case .INTEGER; #through;
      case .FLOAT;   #through;
      case .BOOL;    #through;
      case .POINTER; #through;
      case TYPE_INFO_POINTER_TAG;
         return type.runtime_size;

      case .ARRAY;
         tia := cast(*Type_Info_Array) type;
         return ifx tia.array_type == .FIXED then GetSmallestScalarSize(tia.element_type) else 8; // a view is a count and a pointer

      case .STRUCT;
         assert(!IsRayQueryOrHitObject(type), "a % cant be in a union", TypeName(type));
         result := 8;
         for GetStructMembers(cast(*Type_Info_Struct) type)  result = min(result, GetSmallestScalarSize(it.type));
         return result;
   }

   assert(false, "a % cant be in a union", TypeName(type_));
   return 0;
}

DoesTypeContainBool :: (type_: *Type_Info) -> bool {
   type := UnwindVariantsAllTheWay(GetDecoratedType(type_));
   if (IsBoolOrBoolVector(type)) return true;
   if (type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == .FIXED) return DoesTypeContainBool((cast(*Type_Info_Array) type).element_type);
   if (type.type != .STRUCT) return false;

   for GetStructMembers(cast(*Type_Info_Struct) type)  if (DoesTypeContainBool(it.type)) return true;
   return false;
}

DoesTypeContainUnion :: (type_: *Type_Info) -> bool {
   type := UnwindVariantsAllTheWay(GetDecoratedType(type_));
   if (IsUnion(type)) return true;
   if (type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == .FIXED) return DoesTypeContainUnion((cast(*Type_Info_Array) type).element_type);
   if (type.type != .STRUCT) return false;

   for GetStructMembers(cast(*Type_Info_Struct) type)  if (DoesTypeContainUnion(it.type)) return true;
   return false;
}

// the type of a member in the spirv struct. the members of a decorationless copy are decorationless too
GetSpirvMemberType :: (structType: *Type_Info, member: Type_Info_Struct_Member) -> *Type_Info {
   type := ConvertJaiTypeIfNecessary(member.type, member.notes);
   return ifx IsDecorationlessType(structType) then GetFunctionStorageClassType(type) else type;
}

// the index (in GetStructMembers) of the member a tag value selects: 1 for .Circle ,, radius: f32;
// -1 if there is none, jai allows it
GetMemberOfTag :: (tis: *Type_Info_Struct, tagValue: u64) -> int {
   tagSize := GetStructMembers(tis)[0].type.runtime_size;
   mask := ifx tagSize == 8 then U64_MAX else (cast(u64) 1 << (tagSize * 8)) - 1;

   for tis.tagged_union_bindings {
      if ((it.constant_value & mask) != (tagValue & mask)) continue;
      for member: GetStructMembers(tis)  if (member.name == tis.members[it.member_index].name) return it_index;
   }

   return -1;
}

//
// .Circle ,, radius: f32 = 1;     in the block of a union
// the Compiler module declares the kind of this node but not the node itself (as of beta 0.3.003). this is what it looks like in memory.
//
CodeTaggedUnionBinding :: struct {
   using base: Code_Node;
   tag:         *Code_Node;
   declaration: *Code_Declaration;
}

// the declaration of a member of a struct, also one that is in the struct because of using. null if there is none.
// the members of the block are in the block no matter how they are declared (a: T, a, b: T, using a: T, in an #if or an #insert), but the ones with a tag are only in the statements.
GetMemberDeclaration :: (cs: *Code_Struct, name: string) -> *Code_Declaration {
   for cs.block.members  if (it.kind == .DECLARATION && it.name == name) return cast(*Code_Declaration) it;

   for statement: cs.block.statements {
      if (statement.kind != .TAGGED_UNION_BINDING) continue;
      declaration := (cast(*CodeTaggedUnionBinding) statement).declaration;
      assert(declaration != null && declaration.kind == .DECLARATION, "the layout of the tagged union bindings has changed in the jai compiler, see CodeTaggedUnionBinding. loc: %", GetLocationString(statement));
      if (declaration.name == name) return declaration;
   }

   return null;
}

//
// the address of a member (or of something in it) of a union that is not in buffer memory. it is not a pointer in spirv:
// it is the pointer to the union and the offset in its storage. it is given a fake ssa id that is passed around like the id of a pointer:
//    - Load and Store know it, they load and store the units
//    - DoDotsAndArraySubscripts knows it, a member or an element of it is another UnionAddress
// it must never be written in an instruction, WriteSingleInstruction checks this.
//
UnionAddress :: struct {
   unionSSAId:    SSAId; // the pointer to the union
   storageClass:  SpvStorageClass;
   storageIndex:  s64;   // the index of the storage in the spirv struct
   unit:          s64;   // see UnionLayout
   offset:        s64;   // in bytes, in the storage
   indexSSAId:    SSAId; // the part of the offset that is only known at runtime, in units (s32). 0 if there is none
}

UNION_ADDRESS_FIRST_ID: u32 : 0x8000_0000;

IsUnionAddress :: (ssaId: SSAId) -> bool {
   return cast(u32) ssaId >= UNION_ADDRESS_FIRST_ID && cast(u32) ssaId < VECTOR_PART_FIRST_ID;
}

AddUnionAddress :: (data: *CompilationData, address: UnionAddress) -> SSAId {
   array_add(*data.unionAddresses, address);
   return cast(SSAId) (UNION_ADDRESS_FIRST_ID + cast(u32) (data.unionAddresses.count - 1));
}

GetUnionAddress :: (data: *CompilationData, ssaId: SSAId) -> UnionAddress {
   assert(IsUnionAddress(ssaId));
   return data.unionAddresses[cast(u32) ssaId - UNION_ADDRESS_FIRST_ID];
}

OffsetUnionAddress :: (data: *CompilationData, ssaId: SSAId, bytes: s64) -> SSAId {
   address := GetUnionAddress(data, ssaId);
   address.offset += bytes;
   return AddUnionAddress(data, address);
}

// address[indexNode], for a fixed array
IndexUnionAddress :: (data: *CompilationData, b: *BuilderType, ssaId: SSAId, indexNode: *Code_Node, elementSize: s64, currentFunction: *Code_Procedure_Header) -> SSAId {
   index, isConstant := EvaluateConstant(data, indexNode);
   if (isConstant && index.kind == .Int) return OffsetUnionAddress(data, ssaId, (cast,no_check(s64) index.bits) * elementSize);

   address := GetUnionAddress(data, ssaId);
   assert(elementSize % address.unit == 0, "loc: %", GetLocationString(indexNode));

   s32Type := cast(*Type_Info) s32;
   indexSSAId := GenerateInstructions(data, indexNode, null, b, currentFunction, .{ spirvShouldHaveBeenType = s32Type });
   if (elementSize != address.unit) indexSSAId = EmitValue(data, b, .IMul, s32Type, indexSSAId, S32Constant(data, elementSize / address.unit));
   if (address.indexSSAId != 0)     indexSSAId = EmitValue(data, b, .IAdd, s32Type, address.indexSSAId, indexSSAId);

   address.indexSSAId = indexSSAId;
   return AddUnionAddress(data, address);
}

//
// the address of some components of a vector: v.xy (an #overlay member) or the "xz" of a swizzle. it is not a pointer in spirv, there are only pointers to a vector and to one component.
// like a UnionAddress it is given a fake ssa id that is passed around like the id of a pointer:
//    - Load loads the vector and shuffles it. Store stores the components one by one, so the other components are never written (another invocation can be writing them)
//    - DoMemberAccess knows it, a member of it is another VectorPart or a component of the vector
// it must never be written in an instruction, WriteSingleInstruction checks this.
//
VectorPart :: struct {
   vectorSSAId:   SSAId; // the pointer to the vector. it can be a UnionAddress (only in swizzle, v.xy of a vector in a union is a UnionAddress itself)
   storageClass:  SpvStorageClass;
   vectorType:    *Type_Info;
   components:    [] int; // the indices of the components in the vector, there is more than one
}

VECTOR_PART_FIRST_ID: u32 : 0xC000_0000;

IsVectorPart :: (ssaId: SSAId) -> bool {
   return cast(u32) ssaId >= VECTOR_PART_FIRST_ID && cast(u32) ssaId != U32_MAX; // U32_MAX is used for "not set"
}

AddVectorPart :: (data: *CompilationData, part: VectorPart) -> SSAId {
   array_add(*data.vectorParts, part);
   return cast(SSAId) (VECTOR_PART_FIRST_ID + cast(u32) (data.vectorParts.count - 1));
}

GetVectorPart :: (data: *CompilationData, ssaId: SSAId) -> VectorPart {
   assert(IsVectorPart(ssaId));
   return data.vectorParts[cast(u32) ssaId - VECTOR_PART_FIRST_ID];
}

// the components are the ones of the part: the "zx" of v.yzw is the "wy" of v
GetPartOfVectorPart :: (part: VectorPart, components: [] int) -> VectorPart {
   result := part;
   result.components = NewArray(components.count, int);
   for components  result.components[it_index] = part.components[it];
   return result;
}

// the components a member of a vector is: 1, 2 for yz, 2 for z
GetOverlayComponents :: (vectorType: *Type_Info, member: Type_Info_Struct_Member) -> [] int {
   componentSize := GetStructMembers(cast(*Type_Info_Struct) vectorType)[0].type.runtime_size;
   result := NewArray(member.type.runtime_size / componentSize, int);
   for * result  it.* = member.offset_in_bytes / componentSize + it_index;
   return result;
}

// the components of the string that is baked into an instance of swizzle
GetSwizzleComponents :: (header: *Code_Procedure_Header, node: *Code_Node) -> [] int {
   assert(header.constants_block != null, "loc: %", GetLocationString(node));
   for header.constants_block.members {
      if (it.kind != .DECLARATION) continue;
      cd := cast(*Code_Declaration) it;
      if (cd.name != "components") continue;

      assert(cd.expression != null && cd.expression.kind == .LITERAL && (cast(*Code_Literal) cd.expression).value_type == .STRING, "the components of % are not known. loc: %", SWIZZLE_NAME, GetLocationString(node));
      names := (cast(*Code_Literal) cd.expression)._string;
      result := NewArray(names.count, int);
      for names  result[it_index] = VectorComponentIndex(it);
      return result;
   }

   assert(false, "the components of % are not known. loc: %", SWIZZLE_NAME, GetLocationString(node));
   return .[];
}

EmitVectorShuffle :: (data: *CompilationData, b: *BuilderType, type: *Type_Info, vectorSSAId: SSAId, components: [] int) -> SSAId {
   resultSSAId := GetNextSSAId(data);
   operands: [..] Any;
   array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = type }));
   array_add(*operands, resultSSAId, vectorSSAId, vectorSSAId);
   for components  array_add(*operands, ac(it));

   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .VectorShuffle, .. operands);
   return resultSSAId;
}

LoadVectorPart :: (data: *CompilationData, b: *BuilderType, type: *Type_Info, part: VectorPart) -> SSAId {
   vectorSSAId := Load(data, b, .{ type = ._Type, _type = part.vectorType }, part.vectorSSAId, part.storageClass);
   return EmitVectorShuffle(data, b, type, vectorSSAId, part.components);
}

GetComponentPointer :: (data: *CompilationData, b: *BuilderType, part: VectorPart, index: int) -> SSAId {
   componentType := GetStructMembers(cast(*Type_Info_Struct) part.vectorType)[0].type;
   component := part.components[index];
   if (IsUnionAddress(part.vectorSSAId)) return OffsetUnionAddress(data, part.vectorSSAId, component * componentType.runtime_size);
   return EmitAccessChain(data, b, GetPointerTypeIdentifier(componentType, part.storageClass), part.vectorSSAId, .[S32Constant(data, component)]);
}

StoreVectorPart :: (data: *CompilationData, b: *BuilderType, part: VectorPart, valueSSAId: SSAId) {
   componentType := GetStructMembers(cast(*Type_Info_Struct) part.vectorType)[0].type;
   for part.components {
      componentSSAId := EmitCompositeExtract(data, b, .{ type = ._Type, _type = componentType }, valueSSAId, .[it_index], fromVector = true);
      Store(data, b, GetComponentPointer(data, b, part, it_index), componentSSAId, part.storageClass, componentType);
   }
}

// *v.xy in buffer memory: the address of the first component is cast to a pointer to the part. the components are next to each other, only a swizzle has other ones
GetPointerToVectorPart :: (data: *CompilationData, b: *BuilderType, part: VectorPart, pointerType: *Type_Info) -> SSAId {
   assert(part.storageClass == .PhysicalStorageBuffer);
   for part.components  assert(it == part.components[0] + it_index);
   return EmitValue(data, b, .Bitcast, pointerType, GetComponentPointer(data, b, part, 0));
}

//
// goes from a vector to one of its #overlay members, or from a part of a vector to one of its members.
// the vector is what the base and the indices access. after this the base is the member and there are no indices, except when the member is a single component of a part:
// then the base is the vector and the index is the component.
//
EnterVectorPart :: (data: *CompilationData, b: *BuilderType, vectorType: *Type_Info, member: Type_Info_Struct_Member, baseSSAId: *SSAId, baseSpirvType: **Type_Info, indices: *[..] SSAId, literalIndices: *[..] int) {
   components := GetOverlayComponents(vectorType, member);

   if (IsVectorPart(baseSSAId.*)) {
      part := GetPartOfVectorPart(GetVectorPart(data, baseSSAId.*), components);
      if (components.count == 1) {
         baseSSAId.* = part.vectorSSAId;
         baseSpirvType.* = GetPointerType(part.vectorType, part.storageClass);
         array_add(indices, S32Constant(data, part.components[0]));
      } else {
         baseSSAId.* = AddVectorPart(data, part);
         baseSpirvType.* = GetPointerType(member.type, part.storageClass);
      }
      return;
   }

   if (baseSpirvType.*.type != TYPE_INFO_POINTER_TAG) {
      // a value: a by-value parameter, a returned vector...
      vectorSSAId := baseSSAId.*;
      if (literalIndices.count > 0) vectorSSAId = EmitCompositeExtract(data, b, .{ type = ._Type, _type = vectorType }, vectorSSAId, literalIndices.*);
      array_reset(literalIndices);
      baseSSAId.* = EmitVectorShuffle(data, b, member.type, vectorSSAId, components);
      baseSpirvType.* = member.type;
      return;
   }

   basePointerType := cast(*TypeInfoPointer) baseSpirvType.*;
   storageClass := basePointerType.storageClass;
   vectorSSAId := baseSSAId.*;
   if (indices.count > 0) {
      if (storageClass == .PhysicalStorageBuffer) vectorSSAId = GetPointerWithMatrixLayout(data, b, vectorSSAId, basePointerType.pointerTo);
      vectorSSAId = EmitAccessChain(data, b, GetPointerTypeIdentifier(vectorType, storageClass), vectorSSAId, indices.*);
   }
   array_reset(indices);
   baseSSAId.* = AddVectorPart(data, .{ vectorSSAId = vectorSSAId, storageClass = storageClass, vectorType = vectorType, components = components });
   baseSpirvType.* = GetPointerType(member.type, storageClass);
}

//
// goes from the union to one of its members (not the tag).
// the union is what the base and the indices access. after this the base is the address of the member and there are no indices.
// returns true if the union was a value: it is copied to a variable, so the address is not of the union itself.
//
EnterUnion :: (data: *CompilationData, b: *BuilderType, unionType: *Type_Info, member: Type_Info_Struct_Member, baseSSAId: *SSAId, baseSpirvType: **Type_Info, indices: *[..] SSAId, literalIndices: *[..] int) -> isCopy: bool {
   layout := GetUnionLayout(cast(*Type_Info_Struct) GetDecoratedType(unionType));
   memberType := GetSpirvMemberType(unionType, member);
   offset := member.offset_in_bytes - layout.offset;
   storageIndex := ifx layout.hasTag then 1 else 0;

   isCopy := baseSpirvType.*.type != TYPE_INFO_POINTER_TAG;
   if (isCopy) {
      // a value can be decorated although its node is not (a returned struct), the parts of it are too
      variableType := GetFunctionStorageClassType(unionType);
      valueType := ifx IsDecorationlessType(baseSpirvType.*) then variableType else GetDecoratedType(unionType);

      unionSSAId := baseSSAId.*;
      if (literalIndices.count > 0) unionSSAId = EmitCompositeExtract(data, b, .{ type = ._Type, _type = valueType }, unionSSAId, literalIndices.*);
      array_reset(literalIndices);

      if (!CompareType(variableType, valueType)) unionSSAId = EmitValue(data, b, .CopyLogical, variableType, unionSSAId);

      pointerType := GetPointerType(variableType, .Function);
      variableSSAId := GetNextSSAId(data);
      WriteSingleInstruction(data.generalBuilder, .Variable, GetSSAId(data, .{ type = ._Type, _type = pointerType }), variableSSAId, SpvStorageClass.Function);
      WriteSingleInstructionIfReachable(b, *data.isBlockReachable, .Store, variableSSAId, unionSSAId);
      baseSSAId.* = variableSSAId;
      baseSpirvType.* = pointerType;
   }

   storageClass := (cast(*TypeInfoPointer) baseSpirvType.*).storageClass;
   memberPointerType := GetPointerType(memberType, storageClass);

   if (storageClass == .PhysicalStorageBuffer) {
      // an empty struct has no unit in the storage if nothing else in the union has a size
      unitType := GetUnsignedType(layout.unit);
      assert(layout.count > 0 && offset % layout.unit == 0, "union: %, member: %", TypeName(unionType), member.name);

      array_add(indices, S32Constant(data, storageIndex), S32Constant(data, offset / layout.unit));
      memberSSAId := EmitAccessChain(data, b, GetPointerTypeIdentifier(unitType, storageClass), baseSSAId.*, indices.*);

      if (!CompareType(memberType, unitType)) memberSSAId = EmitValue(data, b, .Bitcast, memberPointerType, memberSSAId);
      baseSSAId.* = memberSSAId;
   } else {
      unionSSAId := baseSSAId.*;
      if (indices.count > 0) unionSSAId = EmitAccessChain(data, b, GetPointerTypeIdentifier(unionType, storageClass), unionSSAId, indices.*);
      baseSSAId.* = AddUnionAddress(data, .{ unionSSAId = unionSSAId, storageClass = storageClass, storageIndex = storageIndex, unit = layout.unit, offset = offset });
   }

   array_reset(indices);
   baseSpirvType.* = memberPointerType;
   return isCopy;
}

// an instruction that has a result
EmitValue :: (data: *CompilationData, b: *BuilderType, op: SpvOp, type: *Type_Info, ssaIds: ..SSAId) -> SSAId {
   resultSSAId := GetNextSSAId(data);
   operands: [..] Any;
   array_add(*operands, GetSSAId(data, .{ type = ._Type, _type = type }));
   array_add(*operands, resultSSAId);
   for ssaIds  array_add(*operands, ac(it));

   WriteSingleInstructionIfReachable(b, *data.isBlockReachable, op, .. operands);
   return resultSSAId;
}

S32Constant :: (data: *CompilationData, value: s64) -> SSAId {
   return GetSSAId(data, .{ type = .IntLiteral, intLiteral = .{ unsigned = false, value._s64 = value, bitSize = 32 } });
}

// size: in bytes
UnsignedConstant :: (data: *CompilationData, value: u64, size: s64) -> SSAId {
   return GetSSAId(data, UnsignedLiteral(value, size));
}

UnsignedLiteral :: (value: u64, size: s64) -> Identifier {
   return .{ type = .IntLiteral, intLiteral = .{ unsigned = true, value._u64 = value, bitSize = size * 8 } };
}

GetUnionUnitPointer :: (data: *CompilationData, b: *BuilderType, address: UnionAddress, unitIndex: s64) -> SSAId {
   indexSSAId := address.indexSSAId;
   if (indexSSAId == 0)     indexSSAId = S32Constant(data, unitIndex);
   else if (unitIndex != 0) indexSSAId = EmitValue(data, b, .IAdd, cast(*Type_Info) s32, indexSSAId, S32Constant(data, unitIndex));

   return EmitAccessChain(data, b, GetPointerTypeIdentifier(GetUnsignedType(address.unit), address.storageClass), address.unionSSAId, .[S32Constant(data, address.storageIndex), indexSSAId]);
}

//
// a value that is in the storage of a union, and the units a value is made of.
// a value is taken apart into its scalars. a scalar that is bigger than a unit is a vector of units, OpBitcast converts between them
// (the first component has the lowest bits, like the bytes in memory). an 8 byte scalar of 1 byte units goes through u32x2, vectors have at most 4 components.
//
LoadFromUnion :: (data: *CompilationData, b: *BuilderType, type: *Type_Info, address: UnionAddress) -> SSAId {
   At :: (address: UnionAddress, bytes: s64) -> UnionAddress #expand {
      result := address;
      result.offset += bytes;
      return result;
   }

   // returns an unsigned integer
   LoadBits :: (data: *CompilationData, b: *BuilderType, address: UnionAddress, size: s64) -> SSAId {
      assert(address.offset % address.unit == 0 && size % address.unit == 0, "a scalar in a union is not aligned (#no_padding?), this is not supported");
      if (size == address.unit) {
         unitPointer := GetUnionUnitPointer(data, b, address, address.offset / address.unit);
         return Load(data, b, .{ type = ._Type, _type = GetUnsignedType(address.unit) }, unitPointer, SpvStorageClass.Function);
      }

      partSize := ifx size / address.unit > 4 then size / 2 else address.unit;
      parts: [..] SSAId;
      parts.allocator = temp;
      for 0..size / partSize - 1  array_add(*parts, LoadBits(data, b, At(address, it * partSize), partSize));

      vectorSSAId := EmitValue(data, b, .CompositeConstruct, GetUnsignedType(partSize, parts.count), .. parts);
      return EmitValue(data, b, .Bitcast, GetUnsignedType(size), vectorSSAId);
   }

   parts: [..] SSAId;
   parts.allocator = temp;
   partTypes: [..] *Type_Info;
   partTypes.allocator = temp;

   Part :: (partType: *Type_Info, bytes: s64, caller := #scope_caller) #expand {
      array_add(*caller.parts, LoadFromUnion(caller.data, caller.b, partType, At(caller.address, bytes)));
      array_add(*caller.partTypes, partType);
   }

   info, isNumeric := GetNumericInfo(type);
   if (isNumeric) {
      if (info.components > 1) {
         componentType := GetNumericType(info.kind, info.bitSize, 1);
         for 0..info.components - 1  array_add(*parts, LoadFromUnion(data, b, componentType, At(address, it * componentType.runtime_size)));
         return EmitValue(data, b, .CompositeConstruct, type, .. parts);
      }

      size := ifx info.kind == .Bool then 1 else info.bitSize / 8;
      bitsSSAId := LoadBits(data, b, address, size);
      if (info.kind == .Bool)     return EmitValue(data, b, .INotEqual, type, bitsSSAId, UnsignedConstant(data, 0, size));
      if (info.kind == .Unsigned) return bitsSSAId;
      return EmitValue(data, b, .Bitcast, type, bitsSSAId);
   }

   if (type.type == TYPE_INFO_POINTER_TAG) {
      assert((cast(*TypeInfoPointer) type).storageClass == .PhysicalStorageBuffer, "a pointer to % memory cant be stored in a union", (cast(*TypeInfoPointer) type).storageClass);
      return EmitValue(data, b, .ConvertUToPtr, type, LoadBits(data, b, address, 8));
   }

   memoryType := UnwindVariantsAllTheWay(GetDecoratedType(type));
   if (memoryType.type == .ARRAY) {
      tia := cast(*Type_Info_Array) UnwindVariantsAllTheWay(type); // also a matrix, it is an array of its columns
      if tia.array_type == {
         case .FIXED;
            for 0..tia.array_count - 1  Part(tia.element_type, it * tia.element_type.runtime_size);
         case .VIEW;
            Part(cast(*Type_Info) s64, 0);
            Part(GetPointerType(tia.element_type, .PhysicalStorageBuffer), 8);
         case; assert(false, "array type: %", tia.array_type);
      }
      return EmitStructOrArray(data, b, type, parts, partTypes);
   }

   assert(memoryType.type == .STRUCT, "a % cant be in a union", TypeName(type));
   for GetSpirvStructMembers(cast(*Type_Info_Struct) memoryType)  Part(GetSpirvMemberType(type, it), it.offset_in_bytes);
   return EmitStructOrArray(data, b, type, parts, partTypes);
}

UnionUnit :: struct {
   index: s64; // from the start of the value
   ssaId: SSAId;
}

// offset: where the value is, in bytes
GetUnionUnits :: (data: *CompilationData, b: *BuilderType, valueSSAId: SSAId, type: *Type_Info, offset: s64, unit: s64, units: *[..] UnionUnit) {
   // bits is an unsigned integer
   SplitBits :: (data: *CompilationData, b: *BuilderType, bitsSSAId: SSAId, size: s64, offset: s64, unit: s64, units: *[..] UnionUnit) {
      assert(offset % unit == 0 && size % unit == 0, "a scalar in a union is not aligned (#no_padding?), this is not supported");
      if (size == unit) {
         array_add(units, .{ index = offset / unit, ssaId = bitsSSAId });
         return;
      }

      partSize := ifx size / unit > 4 then size / 2 else unit;
      partCount := size / partSize;
      vectorSSAId := EmitValue(data, b, .Bitcast, GetUnsignedType(partSize, partCount), bitsSSAId);
      for 0..partCount - 1 {
         partSSAId := EmitCompositeExtract(data, b, .{ type = ._Type, _type = GetUnsignedType(partSize) }, vectorSSAId, .[it]);
         SplitBits(data, b, partSSAId, partSize, offset + it * partSize, unit, units);
      }
   }

   Part :: (partType: *Type_Info, index: s64, partOffset: s64, caller := #scope_caller) #expand {
      partSSAId := EmitCompositeExtract(caller.data, caller.b, .{ type = ._Type, _type = partType }, caller.valueSSAId, .[index], fromVector = IsNumericVector(caller.type));
      GetUnionUnits(caller.data, caller.b, partSSAId, partType, caller.offset + partOffset, caller.unit, caller.units);
   }

   info, isNumeric := GetNumericInfo(type);
   if (isNumeric) {
      if (info.components > 1) {
         componentType := GetNumericType(info.kind, info.bitSize, 1);
         for 0..info.components - 1  Part(componentType, it, it * componentType.runtime_size);
         return;
      }

      size := ifx info.kind == .Bool then 1 else info.bitSize / 8;
      bitsSSAId := valueSSAId;
      if (info.kind == .Bool)          bitsSSAId = EmitValue(data, b, .Select, GetUnsignedType(size), valueSSAId, UnsignedConstant(data, 1, size), UnsignedConstant(data, 0, size));
      else if (info.kind != .Unsigned) bitsSSAId = EmitValue(data, b, .Bitcast, GetUnsignedType(size), valueSSAId);
      SplitBits(data, b, bitsSSAId, size, offset, unit, units);
      return;
   }

   if (type.type == TYPE_INFO_POINTER_TAG) {
      assert((cast(*TypeInfoPointer) type).storageClass == .PhysicalStorageBuffer, "a pointer to % memory cant be stored in a union", (cast(*TypeInfoPointer) type).storageClass);
      SplitBits(data, b, EmitValue(data, b, .ConvertPtrToU, GetUnsignedType(8), valueSSAId), 8, offset, unit, units);
      return;
   }

   memoryType := UnwindVariantsAllTheWay(GetDecoratedType(type));
   if (memoryType.type == .ARRAY) {
      tia := cast(*Type_Info_Array) UnwindVariantsAllTheWay(type);
      if tia.array_type == {
         case .FIXED;
            for 0..tia.array_count - 1  Part(tia.element_type, it, it * tia.element_type.runtime_size);
         case .VIEW;
            Part(cast(*Type_Info) s64, 0, 0);
            Part(GetPointerType(tia.element_type, .PhysicalStorageBuffer), 1, 8);
         case; assert(false, "array type: %", tia.array_type);
      }
      return;
   }

   assert(memoryType.type == .STRUCT, "a % cant be in a union", TypeName(type));
   for GetSpirvStructMembers(cast(*Type_Info_Struct) memoryType)  Part(GetSpirvMemberType(type, it), it_index, it.offset_in_bytes);
}

StoreToUnion :: (data: *CompilationData, b: *BuilderType, address: UnionAddress, valueSSAId: SSAId, type: *Type_Info) {
   units: [..] UnionUnit;
   GetUnionUnits(data, b, valueSSAId, type, address.offset, address.unit, *units);

   for units {
      unitPointer := GetUnionUnitPointer(data, b, address, it.index);
      Store(data, b, unitPointer, it.ssaId, SpvStorageClass.Function, GetUnsignedType(address.unit));
   }
}

//
// union constants. the bytes of the members are put in the storage at compile time.
//

// writes what the constant is in memory to the start of bytes
WriteConstantBytes :: (identifier: Identifier, type: *Type_Info, bytes: [] u8) {
   memset(bytes.data, 0, type.runtime_size);

   if identifier.type == {
      case .NullConstant;
      case .IntLiteral;     memcpy(bytes.data, *identifier.intLiteral.value._u64, identifier.intLiteral.bitSize / 8);
      case .FloatLiteral;   memcpy(bytes.data, *identifier.floatLiteral, 4);
      case .Float64Literal; memcpy(bytes.data, *identifier.float64Literal, 8);
      case .BoolLiteral;    bytes[0] = ifx identifier.boolLiteral then cast(u8) 1 else 0;

      case .CompositeLiteral;
         compositeType := UnwindVariantsAllTheWay(GetDecoratedType(identifier.compositeLiteral.type));
         for argument, index: identifier.compositeLiteral.arguments {
            if (compositeType.type == .ARRAY) {
               elementType := (cast(*Type_Info_Array) compositeType).element_type;
               WriteConstantBytes(argument.*, elementType, array_view(bytes, index * elementType.runtime_size));
            } else {
               member := GetSpirvStructMembers(cast(*Type_Info_Struct) compositeType)[index];
               WriteConstantBytes(argument.*, member.type, array_view(bytes, member.offset_in_bytes));
            }
         }

      case; assert(false, "a constant in a union cant be %", identifier.type);
   }
}

// bytes: of the whole union. the tag is given seperately, it is ignored if the union doesnt have one
MakeUnionConstant :: (tis: *Type_Info_Struct, tag: Identifier, bytes: [] u8) -> Identifier {
   layout := GetUnionLayout(tis);
   arguments: [..] *Identifier;

   if (layout.hasTag) {
      tagArgument := New(Identifier);
      tagArgument.* = tag;
      array_add(*arguments, tagArgument);
   }

   if (layout.count > 0) {
      storageType := layout.spirvMembers[layout.spirvMembers.count - 1].type;
      storage := New(Identifier);
      storage.* = .{ type = .CompositeLiteral, compositeLiteral = .{ type = storageType } };
      storage.compositeLiteral.arguments = NewArray(layout.count, *Identifier);

      for * storage.compositeLiteral.arguments {
         value: u64;
         memcpy(*value, bytes.data + layout.offset + it_index * layout.unit, layout.unit);
         unit := New(Identifier);
         unit.* = UnsignedLiteral(value, layout.unit);
         it.* = unit;
      }
      array_add(*arguments, storage);
   }

   return .{ type = .CompositeLiteral, compositeLiteral = .{ type = cast(*Type_Info) tis, arguments = arguments } };
}

//
// like jai, a tagged union that is declared without a value has the default tag, and the default value of the member that tag selects. the rest is zero.
//
// a struct literal that doesnt give the union a value (T.{}, or a literal of a struct that has the union as a member) should be the same,
// but jai (as of beta 0.3.003) writes the default values of all the members in order there, so the last one wins. likeLiteral returns that.
//
GetUnionDefaultValue :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, tis: *Type_Info_Struct, likeLiteral := false) -> Identifier, bytes: [] u8 {
   assert(IsTaggedUnion(tis), "union % has no tag but its members have default values, jai doesnt define which one it gets. give the union a tag or remove the default values", tis.name);

   bytes := NewArray(tis.runtime_size, u8);
   tag := GetMemberDefaultIdentifier(data, general, function, currentFunction, tis, 0);
   tagValue: u64;
   WriteConstantBytes(tag, GetStructMembers(tis)[0].type, bytes);
   memcpy(*tagValue, bytes.data, GetStructMembers(tis)[0].type.runtime_size);

   selected := GetMemberOfTag(tis, tagValue);
   for GetStructMembers(tis) {
      if (it_index == 0 || (it_index != selected && !likeLiteral)) continue;
      member := GetMemberDefaultIdentifier(data, general, function, currentFunction, tis, it_index);
      WriteConstantBytes(member, it.type, array_view(bytes, it.offset_in_bytes));
   }

   return MakeUnionConstant(tis, tag, bytes), bytes;
}

// see GetUnionDefaultValue. it is an error if a union that a struct literal gives no value to is different in jai than a declared one
AssertUnionDefaultsInLiteral :: (data: *CompilationData, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header, type_: *Type_Info, node: *Code_Node) {
   type := GetDecoratedType(type_);
   if (!HasDefaultValues(type)) return;

   if (type.type == .ARRAY) {
      AssertUnionDefaultsInLiteral(data, general, function, currentFunction, (cast(*Type_Info_Array) type).element_type, node);
      return;
   }

   tis := cast(*Type_Info_Struct) type;
   if (IsUnion(tis)) {
      _, declared := GetUnionDefaultValue(data, general, function, currentFunction, tis);
      _, literal  := GetUnionDefaultValue(data, general, function, currentFunction, tis, likeLiteral = true);
      assert(memcmp(declared.data, literal.data, declared.count) == 0, "this struct literal doesnt give union % a value. jai writes the default values of all of its members in order there and the last one wins, it doesnt get the default value of the member its tag selects. give it a tag and a value, or declare the member of the default tag last. loc: %", tis.name, GetLocationString(node));
   }

   for GetStructMembers(tis)  if (GetStructMemberDefaultValue(tis, it_index) == null) AssertUnionDefaultsInLiteral(data, general, function, currentFunction, it.type, node);
}

// a struct literal of a tagged union. jai only allows T.{} or a tag and the value of the member it selects, and the tag has to be a constant
GenerateUnionLiteral :: (data: *CompilationData, literal: *Code_Literal, type: *Type_Info, general: *BuilderType, function: *BuilderType, currentFunction: *Code_Procedure_Header) -> SSAId, Identifier {
   tis := cast(*Type_Info_Struct) type;
   assert(IsTaggedUnion(tis), "union: %, loc: %", tis.name, GetLocationString(literal));
   layout := GetUnionLayout(tis);
   members := GetStructMembers(tis);
   expressions := GetStructLiteralMemberExpressions(data, literal, tis);

   if (literal.struct_literal_info.arguments.count == 0) {
      AssertUnionDefaultsInLiteral(data, general, function, currentFunction, type, literal);
      identifier := GetDefaultValueIdentifier(data, general, function, currentFunction, type);
      return GetSSAId(data, identifier), identifier;
   }

   valueIndex := -1;
   for expressions  if (it != null && it_index != 0) valueIndex = it_index;
   assert(expressions[0] != null && valueIndex != -1, "loc: %", GetLocationString(literal));

   tag: Identifier;
   tagSSAId := GenerateInstructions(data, expressions[0], general, function, currentFunction, .{ spirvShouldHaveBeenType = members[0].type }, identifierOut = *tag);
   assert(tag.type != .Invalid, "the tag is not a constant. loc: %", GetLocationString(literal));

   valueType := ConvertJaiTypeIfNecessary(members[valueIndex].type, members[valueIndex].notes);
   offset := members[valueIndex].offset_in_bytes;

   if (IsStructLiteralConstant(data, literal)) {
      value: Identifier;
      _ := GenerateInstructions(data, expressions[valueIndex], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType }, identifierOut = *value);
      assert(value.type != .Invalid, "loc: %", GetLocationString(literal));

      bytes := NewArray(tis.runtime_size, u8);
      WriteConstantBytes(value, valueType, array_view(bytes, offset));
      identifier := MakeUnionConstant(tis, tag, bytes);
      return GetSSAId(data, identifier), identifier;
   }

   valueSSAId := GenerateInstructions(data, expressions[valueIndex], general, function, currentFunction, .{ spirvShouldHaveBeenType = valueType });
   if (layout.count == 0) return EmitValue(data, function, .CompositeConstruct, type, tagSSAId), .{};

   units: [..] UnionUnit;
   GetUnionUnits(data, function, valueSSAId, valueType, offset - layout.offset, layout.unit, *units);

   // the bytes the value doesnt cover are zero. (jai leaves the default values of other members there, but not the same ones for a constant and a runtime value)
   storage := NewArray(layout.count, SSAId);
   for * storage  it.* = UnsignedConstant(data, 0, layout.unit);
   for units      storage[it.index] = it.ssaId;

   storageSSAId := EmitValue(data, function, .CompositeConstruct, layout.spirvMembers[1].type, .. storage);
   return EmitValue(data, function, .CompositeConstruct, type, tagSSAId, storageSSAId), .{};
}

// the members of a struct that are in memory (the constants declared in a struct are members too).
// the index of a member in the spirv struct is its index in this array, except for the members of a union (see GetSpirvStructMembers).
GetStructMembers :: (tis: *Type_Info_Struct) -> [] Type_Info_Struct_Member {
   found, members := table_find(*structMembers, tis);
   if (found) return members;

   result: [..] Type_Info_Struct_Member;
   isVector := IsNumericVector(tis);
   for tis.members {
      if (it.flags & .CONSTANT) continue;
      if (isVector && (it.flags & .OVERLAY)) continue; // xy, xyz... are not components
      array_add(*result, it);
   }

   table_add(*structMembers, tis, result);
   return result;
}

structMembers: Table(*Type_Info_Struct, [] Type_Info_Struct_Member);

// the members that can be accessed. for a vector it is the components (they have the same indices in GetStructMembers) and then its #overlay members: xy, xyz...
GetMembersAndOverlays :: (tis: *Type_Info_Struct) -> [] Type_Info_Struct_Member {
   return ifx IsNumericVector(tis) then tis.members else GetStructMembers(tis);
}

MEMBER_DOESNT_EXIST :: -1;
GetMemberIndex :: (tis: *Type_Info_Struct, memberName: string) -> int {
   for GetStructMembers(tis) {
      if (it.name == memberName) return it_index;
   }

   return MEMBER_DOESNT_EXIST;
}

GetFloatOpFromOperatorType :: (type: Operator_Type) -> SpvOp {
   if type == {
      case #char "+"; return .FAdd;
      case #char "-"; return .FSub;
      case #char "/"; return .FDiv;
      case #char "*"; return .FMul;
      case #char "%"; return .FRem; // jai's % truncates like C, so FRem (sign of the left operand) not FMod.
      case; assert(false, "type: %", type); return 0;
   }
}

GetIntegerOpFromOperatorType :: (type: Operator_Type, signedness: Signedness) -> SpvOp {
   signed := signedness == .Signed;

   if type == {
      case #char "+";            return .IAdd;
      case #char "-";            return .ISub;
      case #char "*";            return .IMul;
      case #char "/";            return ifx signed then SpvOp.SDiv else SpvOp.UDiv;
      case #char "%";            return ifx signed then SpvOp.SRem else SpvOp.UMod;
      case #char "&";            return .BitwiseAnd;
      case #char "|";            return .BitwiseOr;
      case #char "^";            return .BitwiseXor;
      case .SHIFT_LEFT;          return .ShiftLeftLogical;
      case .SHIFT_RIGHT;         return ifx signed then SpvOp.ShiftRightArithmetic else SpvOp.ShiftRightLogical;
      case; assert(false, "type: %", type); return 0;
   }
}

// returns the binary operator a compound assignment applies. for example .MINUS_ASSIGN -> #char "-"
GetOperatorFromCompoundAssignment :: (type: Operator_Type, node: *Code_Node) -> Operator_Type {
   if type == {
      case .PLUS_ASSIGN;         return #char "+";
      case .MINUS_ASSIGN;        return #char "-";
      case .TIMES_ASSIGN;        return #char "*";
      case .DIV_ASSIGN;          return #char "/";
      case .MOD_ASSIGN;          return #char "%";
      case .BITWISE_AND_ASSIGN;  return #char "&";
      case .BITWISE_OR_ASSIGN;   return #char "|";
      case .BITWISE_XOR_ASSIGN;  return #char "^";
      case .SHIFT_LEFT_ASSIGN;   return .SHIFT_LEFT;
      case .SHIFT_RIGHT_ASSIGN;  return .SHIFT_RIGHT;
      case .ROTATE_LEFT_ASSIGN;  return .ROTATE_LEFT;
      case .ROTATE_RIGHT_ASSIGN; return .ROTATE_RIGHT;
      case .LOGICAL_AND_ASSIGN;  return .LOGICAL_AND;
      case .LOGICAL_OR_ASSIGN;   return .LOGICAL_OR;
      case; assert(false, "% is not supported in a shader. loc: %", type, GetLocationString(node)); return 0;
   }
}

// comparison operators
GetComparisonOp :: (type: Operator_Type, kind: NumericKind) -> SpvOp {
   if kind == {
      case .Signed;
         if type == {
            case #char "<";            return .SLessThan;
            case #char ">";            return .SGreaterThan;
            case .LESS_OR_EQUAL;       return .SLessThanEqual;
            case .GREATER_OR_EQUAL;    return .SGreaterThanEqual;
            case .IS_EQUAL;            return .IEqual;
            case .IS_NOT_EQUAL;        return .INotEqual;
         }
      case .Unsigned;
         if type == {
            case #char "<";            return .ULessThan;
            case #char ">";            return .UGreaterThan;
            case .LESS_OR_EQUAL;       return .ULessThanEqual;
            case .GREATER_OR_EQUAL;    return .UGreaterThanEqual;
            case .IS_EQUAL;            return .IEqual;
            case .IS_NOT_EQUAL;        return .INotEqual;
         }
      case .Float;
         // ordered comparisons are false if either operand is NaN, except != which is true. same as c.
         if type == {
            case #char "<";            return .FOrdLessThan;
            case #char ">";            return .FOrdGreaterThan;
            case .LESS_OR_EQUAL;       return .FOrdLessThanEqual;
            case .GREATER_OR_EQUAL;    return .FOrdGreaterThanEqual;
            case .IS_EQUAL;            return .FOrdEqual;
            case .IS_NOT_EQUAL;        return .FUnordNotEqual;
         }
      case .Bool;
         if type == {
            case .IS_EQUAL;            return .LogicalEqual;
            case .IS_NOT_EQUAL;        return .LogicalNotEqual;
         }
   }

   assert(false, "operator % of a % is not supported", OperatorToString(type), kind);
   return 0;
}

StructAnnotateMemberInfo :: struct {
   memberIndex:   int;
   offset:        int;
}

StructAnnotateInfo :: struct {
   memberInfos: [] StructAnnotateMemberInfo;
}

GetAnnotateInfoFromStruct :: (ti: *Type_Info) -> StructAnnotateInfo {
   if (ti.type != .STRUCT) assert(false, sprint("ti.type: %, type is not struct", ti.type));

   tis := cast(*Type_Info_Struct) ti;

   memberInfos := NewArray(GetStructMembers(tis).count, StructAnnotateMemberInfo);

   for GetStructMembers(tis) {
      memberInfos[it_index] = .{
         memberIndex = it_index,
         offset = it.offset_in_bytes,
      };
   }

   return .{
      memberInfos
   };
}

// this function is kaputt since when i implemented storage classes.
// this should take the notes also into account
//    - apila, 26/05/26
// i need this function since "void" is kinda special
GetReturnTypeIdentifier :: (tip: *Type_Info_Procedure) -> Identifier {
   assert(tip.type == .PROCEDURE); // if passed via cast from *Type_Info

   // i need to get rid of .Void and use ._Type and void builtin
   if (tip.return_types.count == 0) {
      return .{ type = .Void };
   }

   if (tip.return_types.count > 1) {
      return .{ type = ._Type, _type = GetMultipleReturnType(tip) };
   }

   // a returned pointer is a PhysicalStorageBuffer pointer like any other pointer that doesnt say otherwise
   returnType := ConvertJaiTypeIfNecessary(tip.return_types[0], string.[]);
   return .{ type = ._Type, _type = returnType };
}

//
// spirv functions return a single value. a procedure that returns more than one value returns a struct of them:
//    F :: () -> s32, f32   becomes   F :: () -> struct { r0: s32; r1: f32; }
// it is a value in the function, so it is a decorationless struct (see TypeInfoDecorationlessCopyOfStruct).
// the procedure types are deduplicated by the compiler so the struct is created once for each list of return types.
//
multipleReturnTypes: Table(*void, *Type_Info); // key: return_types.data of the procedure type

GetMultipleReturnType :: (tip: *Type_Info_Procedure) -> *Type_Info {
   assert(tip.return_types.count > 1);

   found, result := table_find(*multipleReturnTypes, tip.return_types.data);
   if (found) return result;

   tis := New(Type_Info_Struct);
   tis.type = .STRUCT;
   tis.name = sprint("__returns_%__", multipleReturnTypes.count);
   tis.members = NewArray(tip.return_types.count, Type_Info_Struct_Member);

   for tip.return_types {
      tis.members[it_index].name = sprint("r%", it_index);
      tis.members[it_index].type = it;
      tis.runtime_size += it.runtime_size;
   }

   copy := New(TypeInfoDecorationlessCopyOfStruct);
   copy.runtime_size = tis.runtime_size;
   copy.copyOf = tis;

   TableAdd(*multipleReturnTypes, tip.return_types.data, copy);
   return copy;
}

// the type of the member of the struct returned by a procedure with more than one return value (see GetMultipleReturnType)
GetMultipleReturnValueType :: (tip: *Type_Info_Procedure, index: int) -> *Type_Info {
   return GetFunctionStorageClassType(ConvertJaiTypeIfNecessary(tip.return_types[index], string.[]));
}

GetNextSSAId :: (using data: *CompilationData) -> SSAId {
   ssaIota += 1;
   return ssaIota;
}

GetSSAId :: (using data: *CompilationData, identifier: Identifier) -> SSAId {
   value, newlyAdded := find_or_add(*identifierToSSAId, identifier);
   if (!newlyAdded) {
      return value.*;
   }

   value.* = GetNextSSAId(data);
   return value.*;
}

ToSpirvOutputTopology :: (topology: PrimitiveTopology) -> SpvExecutionMode {
   if topology == {
      case .Points;    return .OutputPoints;
      case .Lines;     return .OutputLinesEXT;
      case .Triangles; return .OutputTrianglesEXT;
      case; assert(false, "invalid topology! topology: %", topology); return 0;
   }
}

ToPrimitiveTopology :: (topology: string) -> PrimitiveTopology {
   #if (false) {
   } else if (topology == "points") {
      return .Points;
   } else if (topology == "lines") {
      return .Lines;
   } else if (topology == "triangles") {
      return .Triangles;
   } else {
      assert(false, "invalid topology: %", topology);
      return 0;
   }
}
