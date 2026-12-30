//
// the shader language: the types, the builtin variables and the intrinsics. this is what a shader (and the cpu code that shares its structs) imports.
// it doesnt depend on the compiler, the compiler (compiler.jai) is only loaded when the module is imported with METAPROGRAM = true.
//

#import "Basic";
#import "Math";
#import "String";
#import "SpirvHeaders"; // only enums, the tables below use them

//
// swizzling:
// i want to define the instrinsic vectors like this:
//    s32x4 :: [4] s32;
//
// if i do that i can only use indices, i cant use xyzw. or any other character.
// i want my spirv compiler to work without a need of metaprogram. so i cant support any swizzle operation, simply becasue jai doesnt have support for them.
// i proposed a syntax suggestion on discord regarding the swizzle #swizzle but i think it didnt catch attention of jblow. but i do want to support swizzling because a shading langauge without swizzling is no good.
// so i think my next project is to write a metaprogram that implements swizzling. this is what i have in mind right now (it is different than what ive proposed on discord):
//    s32x4 :: [4] s32; @"swizzle(xr, yg, zb, wa)"
//
// for this i need to first traverse all the declarations and check to see if they have @swizzle, if they have i need to add them into a table. and when traversing the syntax tree when i see an identifier of a swizzled type
// im gonna decipher it into something that the jai compiler understands.
// i need to first trverse through all the declarations to figure out if an identifier is swizzled. because if i dont do it and traverse the syntax tree directly then i cant get the notes (the swizzle data) from just the type itself.
// i think jblow can make it so that there is a function that returns the *Code_Node from given Type or *Type_Info during compilation.
//
//                   - apila, 07/05/26
//

//
// there is a weird thing that if you using struct literals without typing its type front (before the dot)
// then some fields of Code_Node inside the struct literal expression is null. weird.
//       - apila, 14/05/26
//

//
// new vector type stuff:
// im thinking to have this:
//    f32x2 :: #type,distinct [2] f32;
// #type,distinct because in spirv OpTypeArray and OpTypeVector exist.
// i thought maybe doing "[2] f32 @vector" but then the jai type checking wont help me and i have to do vector vs array distinction in DetermineCodeNodeTypes(), which i dont want to do.
// the reason im doing this is beacuse i want to have proper vector types rather than hard coding every vector type like i do know.
// but i think i cant get proper vector types if i use #type,distinct. i still have to compare one by one. i think what im gonna do is im gonna add one more flag to Type_Info_Array.Array_Type: .VECTOR.
// then i need to update the code node types in DetermineCodeNodeTypes(). if i have something like that then i can just check "tia.array_flags" to see if it is a vector or not.
// i think i can apply the same idea to matrix types which uses #type,distinct as of yet. they should be something like:
//    f32x2x2 :: [2] f32x2 @matrix;
// without @matrix it would mean an array of f32x2 (an OpTypeArray of f32x2). @matrix requires that the element type must be a vector type which i can check during compilation.
// this would mean that a new entry to Type_Info_Array.Array_Type: .MATRIX;
// but i dont think this is gonna work out because if i declare a variable of, lets say, a vector type, lets say, f32x3 then since jai compiler thinks that it is just [3] f32, i will basically
// cannot make use of this type because jai will report the type as [3] float. holy shit i just realized you cant add notes to constant declarations. crazy.
// anyways then it doesnt matter wheter you keep the structs or you just turn them into #type,distinct arrays. either way you have to compare types one by one.
//             - apila, 16/09/26
//

// vvvvvv intrinsics vvvvvvvv
//
// jai has no vector types, these structs stand in for them. a cast of a vector (cast,force, jai doesnt allow a plain cast between structs) is a compile error in a shader:
// for structs jai's cast,force reinterprets the bits, for scalars it converts the value, and what it will mean once vectors are real jai types isnt known.
//    vectorcast(T, v) converts each component, like cast does for a scalar: vectorcast(f32x2, s32x2.{ 1, 2 }) is f32x2.{ 1, 2 } (see below).
//    asuint, asint, asfloat reinterpret the bits (of a scalar or a vector).
// (on the cpu, in cpu.jai, a shader is plain jai, so cast,force still works there)
//
// swizzling:
//    color.xy, color.yzw = v          components that are next to each other are #overlay members, they can be read and written like any other member (+=, *color.xy, .{ xy = uv, w = 1 }...).
//    swizzle(color, "zyx")            any components in any order, "xxx" too. the value is a vector of them.
//    swizzle(*color, "xz", value)     color.xz = value. the other components are not touched. a component cant be written twice.
//    r, g, b, a are other names of x, y, z, w: color.a, color.rgb, swizzle(color, "bgr"). one swizzle cant mix them ("xg").
//    they are also names that a using of a vector brings: in { using color; ... } a is color.a, also if there is an a outside of the block.
// the #overlay members are not components: the backend skips them (see GetStructMembers). an access to r, g, b, a is one to x, y, z, w (see GetMemberPath), to any other is a VectorPart.
//
// bool :: bool;
bool2 :: struct { x: bool; y: bool; #overlay (x) r: bool; #overlay (y) g: bool; };
bool3 :: struct { x: bool; y: bool; z: bool; #overlay (x) xy: bool2; #overlay (y) yz: bool2;
   #overlay (x) r: bool; #overlay (y) g: bool; #overlay (z) b: bool; #overlay (x) rg: bool2; #overlay (y) gb: bool2; };
bool4 :: struct { x: bool; y: bool; z: bool; w: bool; #overlay (x) xy: bool2; #overlay (y) yz: bool2; #overlay (z) zw: bool2; #overlay (x) xyz: bool3; #overlay (y) yzw: bool3;
   #overlay (x) r: bool; #overlay (y) g: bool; #overlay (z) b: bool; #overlay (w) a: bool; #overlay (x) rg: bool2; #overlay (y) gb: bool2; #overlay (z) ba: bool2; #overlay (x) rgb: bool3; #overlay (y) gba: bool3; };

u8x2 :: struct { x: u8; y: u8; #overlay (x) r: u8; #overlay (y) g: u8; };
u8x3 :: struct { x: u8; y: u8; z: u8; #overlay (x) xy: u8x2; #overlay (y) yz: u8x2;
   #overlay (x) r: u8; #overlay (y) g: u8; #overlay (z) b: u8; #overlay (x) rg: u8x2; #overlay (y) gb: u8x2; };
u8x4 :: struct { x: u8; y: u8; z: u8; w: u8; #overlay (x) xy: u8x2; #overlay (y) yz: u8x2; #overlay (z) zw: u8x2; #overlay (x) xyz: u8x3; #overlay (y) yzw: u8x3;
   #overlay (x) r: u8; #overlay (y) g: u8; #overlay (z) b: u8; #overlay (w) a: u8; #overlay (x) rg: u8x2; #overlay (y) gb: u8x2; #overlay (z) ba: u8x2; #overlay (x) rgb: u8x3; #overlay (y) gba: u8x3; };

s8x2 :: struct { x: s8; y: s8; #overlay (x) r: s8; #overlay (y) g: s8; };
s8x3 :: struct { x: s8; y: s8; z: s8; #overlay (x) xy: s8x2; #overlay (y) yz: s8x2;
   #overlay (x) r: s8; #overlay (y) g: s8; #overlay (z) b: s8; #overlay (x) rg: s8x2; #overlay (y) gb: s8x2; };
s8x4 :: struct { x: s8; y: s8; z: s8; w: s8; #overlay (x) xy: s8x2; #overlay (y) yz: s8x2; #overlay (z) zw: s8x2; #overlay (x) xyz: s8x3; #overlay (y) yzw: s8x3;
   #overlay (x) r: s8; #overlay (y) g: s8; #overlay (z) b: s8; #overlay (w) a: s8; #overlay (x) rg: s8x2; #overlay (y) gb: s8x2; #overlay (z) ba: s8x2; #overlay (x) rgb: s8x3; #overlay (y) gba: s8x3; };

s16x2 :: struct { x: s16; y: s16; #overlay (x) r: s16; #overlay (y) g: s16; };
s16x3 :: struct { x: s16; y: s16; z: s16; #overlay (x) xy: s16x2; #overlay (y) yz: s16x2;
   #overlay (x) r: s16; #overlay (y) g: s16; #overlay (z) b: s16; #overlay (x) rg: s16x2; #overlay (y) gb: s16x2; };
s16x4 :: struct { x: s16; y: s16; z: s16; w: s16; #overlay (x) xy: s16x2; #overlay (y) yz: s16x2; #overlay (z) zw: s16x2; #overlay (x) xyz: s16x3; #overlay (y) yzw: s16x3;
   #overlay (x) r: s16; #overlay (y) g: s16; #overlay (z) b: s16; #overlay (w) a: s16; #overlay (x) rg: s16x2; #overlay (y) gb: s16x2; #overlay (z) ba: s16x2; #overlay (x) rgb: s16x3; #overlay (y) gba: s16x3; };

u16x2 :: struct { x: u16; y: u16; #overlay (x) r: u16; #overlay (y) g: u16; };
u16x3 :: struct { x: u16; y: u16; z: u16; #overlay (x) xy: u16x2; #overlay (y) yz: u16x2;
   #overlay (x) r: u16; #overlay (y) g: u16; #overlay (z) b: u16; #overlay (x) rg: u16x2; #overlay (y) gb: u16x2; };
u16x4 :: struct { x: u16; y: u16; z: u16; w: u16; #overlay (x) xy: u16x2; #overlay (y) yz: u16x2; #overlay (z) zw: u16x2; #overlay (x) xyz: u16x3; #overlay (y) yzw: u16x3;
   #overlay (x) r: u16; #overlay (y) g: u16; #overlay (z) b: u16; #overlay (w) a: u16; #overlay (x) rg: u16x2; #overlay (y) gb: u16x2; #overlay (z) ba: u16x2; #overlay (x) rgb: u16x3; #overlay (y) gba: u16x3; };

s32x2 :: struct { x: s32; y: s32; #overlay (x) r: s32; #overlay (y) g: s32; };
s32x3 :: struct { x: s32; y: s32; z: s32; #overlay (x) xy: s32x2; #overlay (y) yz: s32x2;
   #overlay (x) r: s32; #overlay (y) g: s32; #overlay (z) b: s32; #overlay (x) rg: s32x2; #overlay (y) gb: s32x2; };
s32x4 :: struct { x: s32; y: s32; z: s32; w: s32; #overlay (x) xy: s32x2; #overlay (y) yz: s32x2; #overlay (z) zw: s32x2; #overlay (x) xyz: s32x3; #overlay (y) yzw: s32x3;
   #overlay (x) r: s32; #overlay (y) g: s32; #overlay (z) b: s32; #overlay (w) a: s32; #overlay (x) rg: s32x2; #overlay (y) gb: s32x2; #overlay (z) ba: s32x2; #overlay (x) rgb: s32x3; #overlay (y) gba: s32x3; };

u32x2 :: struct { x: u32; y: u32; #overlay (x) r: u32; #overlay (y) g: u32; };
u32x3 :: struct { x: u32; y: u32; z: u32; #overlay (x) xy: u32x2; #overlay (y) yz: u32x2;
   #overlay (x) r: u32; #overlay (y) g: u32; #overlay (z) b: u32; #overlay (x) rg: u32x2; #overlay (y) gb: u32x2; };
u32x4 :: struct { x: u32; y: u32; z: u32; w: u32; #overlay (x) xy: u32x2; #overlay (y) yz: u32x2; #overlay (z) zw: u32x2; #overlay (x) xyz: u32x3; #overlay (y) yzw: u32x3;
   #overlay (x) r: u32; #overlay (y) g: u32; #overlay (z) b: u32; #overlay (w) a: u32; #overlay (x) rg: u32x2; #overlay (y) gb: u32x2; #overlay (z) ba: u32x2; #overlay (x) rgb: u32x3; #overlay (y) gba: u32x3; };

s64x2 :: struct { x: s64; y: s64; #overlay (x) r: s64; #overlay (y) g: s64; };
s64x3 :: struct { x: s64; y: s64; z: s64; #overlay (x) xy: s64x2; #overlay (y) yz: s64x2;
   #overlay (x) r: s64; #overlay (y) g: s64; #overlay (z) b: s64; #overlay (x) rg: s64x2; #overlay (y) gb: s64x2; };
s64x4 :: struct { x: s64; y: s64; z: s64; w: s64; #overlay (x) xy: s64x2; #overlay (y) yz: s64x2; #overlay (z) zw: s64x2; #overlay (x) xyz: s64x3; #overlay (y) yzw: s64x3;
   #overlay (x) r: s64; #overlay (y) g: s64; #overlay (z) b: s64; #overlay (w) a: s64; #overlay (x) rg: s64x2; #overlay (y) gb: s64x2; #overlay (z) ba: s64x2; #overlay (x) rgb: s64x3; #overlay (y) gba: s64x3; };

u64x2 :: struct { x: u64; y: u64; #overlay (x) r: u64; #overlay (y) g: u64; };
u64x3 :: struct { x: u64; y: u64; z: u64; #overlay (x) xy: u64x2; #overlay (y) yz: u64x2;
   #overlay (x) r: u64; #overlay (y) g: u64; #overlay (z) b: u64; #overlay (x) rg: u64x2; #overlay (y) gb: u64x2; };
u64x4 :: struct { x: u64; y: u64; z: u64; w: u64; #overlay (x) xy: u64x2; #overlay (y) yz: u64x2; #overlay (z) zw: u64x2; #overlay (x) xyz: u64x3; #overlay (y) yzw: u64x3;
   #overlay (x) r: u64; #overlay (y) g: u64; #overlay (z) b: u64; #overlay (w) a: u64; #overlay (x) rg: u64x2; #overlay (y) gb: u64x2; #overlay (z) ba: u64x2; #overlay (x) rgb: u64x3; #overlay (y) gba: u64x3; };

f32   :: float;
f32x2 :: struct { x: f32; y: f32; #overlay (x) r: f32; #overlay (y) g: f32; };
f32x3 :: struct { x: f32; y: f32; z: f32; #overlay (x) xy: f32x2; #overlay (y) yz: f32x2;
   #overlay (x) r: f32; #overlay (y) g: f32; #overlay (z) b: f32; #overlay (x) rg: f32x2; #overlay (y) gb: f32x2; };
f32x4 :: struct { x: f32; y: f32; z: f32; w: f32; #overlay (x) xy: f32x2; #overlay (y) yz: f32x2; #overlay (z) zw: f32x2; #overlay (x) xyz: f32x3; #overlay (y) yzw: f32x3;
   #overlay (x) r: f32; #overlay (y) g: f32; #overlay (z) b: f32; #overlay (w) a: f32; #overlay (x) rg: f32x2; #overlay (y) gb: f32x2; #overlay (z) ba: f32x2; #overlay (x) rgb: f32x3; #overlay (y) gba: f32x3; };

f64   :: float64;
f64x2 :: struct { x: f64; y: f64; #overlay (x) r: f64; #overlay (y) g: f64; };
f64x3 :: struct { x: f64; y: f64; z: f64; #overlay (x) xy: f64x2; #overlay (y) yz: f64x2;
   #overlay (x) r: f64; #overlay (y) g: f64; #overlay (z) b: f64; #overlay (x) rg: f64x2; #overlay (y) gb: f64x2; };
f64x4 :: struct { x: f64; y: f64; z: f64; w: f64; #overlay (x) xy: f64x2; #overlay (y) yz: f64x2; #overlay (z) zw: f64x2; #overlay (x) xyz: f64x3; #overlay (y) yzw: f64x3;
   #overlay (x) r: f64; #overlay (y) g: f64; #overlay (z) b: f64; #overlay (w) a: f64; #overlay (x) rg: f64x2; #overlay (y) gb: f64x2; #overlay (z) ba: f64x2; #overlay (x) rgb: f64x3; #overlay (y) gba: f64x3; };

// if you define matrix types like these then you cant define operators on them.
// yikes. so two options here:
//    - define a function for the matrix operations.
//    - declare them as struct.
// declaring them as struct requires me to modify some other stuff so that indexing works.
// i guess im gonna go with the function approach
//          - apila, 14/05/26
f32x2x2 :: #type,distinct [2] f32x2;
f32x3x3 :: #type,distinct [3] f32x3;
f32x4x4 :: #type,distinct [4] f32x4;
f32x3x4 :: #type,distinct [4] f32x3; // 4 columns, 3 rows (column major). the type of objecttoworld and worldtoobject

mat2 :: f32x2x2;
mat3 :: f32x3x3;
mat4 :: f32x4x4;

// the bodies are the cpu implementations (see cpu.jai), the backend doesnt look at them
operator *  :: (m: mat4, v: f32x4)  -> f32x4 { return SpirvIntrinsics.mul(m, v); };
operator *  :: (m: mat3, v: f32x3)  -> f32x3 { return SpirvIntrinsics.mul(m, v); };
operator *  :: (m: f32x3x4, v: f32x4) -> f32x3 { return m[0] * v.x + m[1] * v.y + m[2] * v.z + m[3] * v.w; };
operator *  :: (a: mat4, b: mat4)   -> mat4  { return SpirvIntrinsics.mul(a, b); }; // this is not valid jai operation unfortunately :(  - apila, 14/05/26

// arithmetic on vectors. jai typechecks the shader with these, the backend generates the instructions from the operator node itself. their bodies are the cpu implementations (see cpu.jai).
// a scalar operand is broadcast to a vector (vector + scalar is vector + .{ scalar, scalar, ... }), see DoBinaryArithmetic.
// a comparison compares each component, == and != too. the result is a vector of bools: if any(v > 1), if all(a == b)
// jai has no % for floats, so vectors of floats dont have it either: mod(v, 4). % of integers has the sign of the left operand like in jai (-1 % 4 is -1), mod the sign of the right one (mod(-1, 4) is 3).
// v[i] is a component, the index can be a variable: v[i] = 1; v[i] += 2; matrix[column][row]. p[i] of a pointer to a vector is still the vector at p + i.
#insert #run -> string {
   builder: String_Builder;

   Vector :: struct { name: string; scalar: string; isInt: bool; isSigned: bool; }
   VECTORS :: Vector.[
      .{ "u8x2",  "u8",  true,  false }, .{ "u8x3",  "u8",  true,  false }, .{ "u8x4",  "u8",  true,  false },
      .{ "s8x2",  "s8",  true,  true  }, .{ "s8x3",  "s8",  true,  true  }, .{ "s8x4",  "s8",  true,  true  },
      .{ "s16x2", "s16", true,  true  }, .{ "s16x3", "s16", true,  true  }, .{ "s16x4", "s16", true,  true  },
      .{ "u16x2", "u16", true,  false }, .{ "u16x3", "u16", true,  false }, .{ "u16x4", "u16", true,  false },
      .{ "s32x2", "s32", true,  true  }, .{ "s32x3", "s32", true,  true  }, .{ "s32x4", "s32", true,  true  },
      .{ "u32x2", "u32", true,  false }, .{ "u32x3", "u32", true,  false }, .{ "u32x4", "u32", true,  false },
      .{ "s64x2", "s64", true,  true  }, .{ "s64x3", "s64", true,  true  }, .{ "s64x4", "s64", true,  true  },
      .{ "u64x2", "u64", true,  false }, .{ "u64x3", "u64", true,  false }, .{ "u64x4", "u64", true,  false },
      .{ "f32x2", "f32", false, true  }, .{ "f32x3", "f32", false, true  }, .{ "f32x4", "f32", false, true  },
      .{ "f64x2", "f64", false, true  }, .{ "f64x3", "f64", false, true  }, .{ "f64x4", "f64", false, true  },
   ];

   DeclareSubscript :: (builder: *String_Builder, vector: string, scalar: string) {
      print_to_builder(builder, "operator [] :: (v: %, i: int) -> % { return (cast(*%) *v)[i]; }\n", vector, scalar, scalar);
      print_to_builder(builder, "operator *[] :: (v: *%, i: int) -> *% { return (cast(*%) v) + i; }\n", vector, scalar, scalar);
   }

   DeclareOperator :: (builder: *String_Builder, op: string, vector: string, scalar: string, returnType: string) {
      print_to_builder(builder, "operator % :: (a: %, b: %) -> % { % }\n", op, vector, vector, returnType, VectorOperatorBody(op, vector, true,  true));
      print_to_builder(builder, "operator % :: (a: %, b: %) -> % { % }\n", op, vector, scalar, returnType, VectorOperatorBody(op, vector, true,  false));
      print_to_builder(builder, "operator % :: (a: %, b: %) -> % { % }\n", op, scalar, vector, returnType, VectorOperatorBody(op, vector, false, true));
   }

   for v: VECTORS {
      INT_OPERATORS   :: string.["+", "-", "*", "/", "%", "&", "|", "^"];
      FLOAT_OPERATORS :: string.["+", "-", "*", "/"];
      operators: [] string = FLOAT_OPERATORS;
      if (v.isInt) operators = INT_OPERATORS;
      for op: operators  DeclareOperator(*builder, op, v.name, v.scalar, v.name);

      _, count := VectorShape(v.name);
      for op: string.["<", ">", "<=", ">=", "==", "!="]  DeclareOperator(*builder, op, v.name, v.scalar, tprint("bool%", count));

      if (v.isSigned) print_to_builder(*builder, "operator - :: (a: %) -> % { % }\n", v.name, v.name, VectorNegateBody(v.name));
      DeclareSubscript(*builder, v.name, v.scalar);
   }

   for name: string.["bool2", "bool3", "bool4"] {
      for op: string.["==", "!="]  DeclareOperator(*builder, op, name, "bool", name);
      DeclareSubscript(*builder, name, "bool");
   }

   return builder_to_string(*builder);
};

//
// everything a shader uses except the vector types (and their operators) and the types of the intrinsics below (RayFlags, RayQuery, HitObject, MemorySemantics...)
// is a member of spirvIntrinsics: the intrinsic functions, the builtin variables, the descriptor heaps (images, samplers) and the mesh outputs (and their types MeshPerVertex, MeshPerPrimitive).
// so the program that imports this module only gets this one name, the shaders can be in any file of it. a shader brings them in scope with:
//    MeshShader :: (...) {
//       using spirvIntrinsics;
//       SetMeshOutputs(4, 2);
//       ...
// every procedure that uses them has to do it (or write spirvIntrinsics.SetMeshOutputs). a declaration outside of a procedure (a parameter, a member of a struct) names a type of it as spirvIntrinsics.MeshPerVertex.
// spirvIntrinsics is not a value in a shader, it cant be copied, stored or passed. only its members can be used.
// with using spirvIntrinsics; a parameter or a variable in the same scope cant have the name of a member (distance, length, min...), jai reports it. a variable in an inner block can.
//
#insert #run sprint("%: SpirvIntrinsics; @%", INTRINSICS_VARIABLE_NAME, INTRINSIC_NOTE_NAME);

// the flags of TraceRay (and of incomingrayflags), the bits are the ones of the RayFlagsMask of spirv
RayFlags :: enum_flags u32 {
   Opaque;
   NoOpaque;
   TerminateOnFirstHit;
   SkipClosestHitShader;
   CullBackFacingTriangles;
   CullFrontFacingTriangles;
   CullOpaque;
   CullNoOpaque;
   SkipTriangles;
   SkipAABBs;
}

// a ray traced inline from any shader (OpTypeRayQueryKHR). it is a local variable, the RayQuery functions take its address
RayQuery :: struct { }

// what a trace found, its shader is not run yet (OpTypeHitObjectEXT). it is a local variable, the HitObject functions take its address
HitObject :: struct { }

// what RayQueryGetCommittedType and RayQueryGetCandidateType return. the values are the ones of spirv
RayQueryCommitted :: enum u32 {
   None;
   Triangle;
   Generated;   // RayQueryGenerateIntersection
}

RayQueryCandidate :: enum u32 {
   Triangle;
   AABB;
}

// how an atomic orders the other reads and writes of the invocation, the ordering bits of spirv's memory semantics. it has to be a constant.
// Relaxed: only the atomic itself is atomic, nothing is ordered around it.
// Acquire: the reads and writes after the atomic cant happen before it. not on a store.
// Release: the reads and writes before the atomic cant happen after it. not on a load.
// AcquireRelease: both. not on a load or a store.
// when it is not Relaxed the compiler adds the memory it orders: buffer, workgroup and image memory.
MemorySemantics :: enum u32 {
   Relaxed;
   Acquire;
   Release;
   AcquireRelease;
}

// the stage a shader is compiled for. the order is the order of ShaderStages
ShaderType :: enum {
   Task;
   Mesh;
   Fragment;
   Compute;
   Rgen;
   Rchit;
   Rmiss;
   Rahit;   // any hit
   Rint;    // intersection
   Rcall;   // callable
}

// the primitives a mesh shader outputs
PrimitiveTopology :: enum {
   Points;
   Lines;
   Triangles;
}

#scope_module

// the members of spirvIntrinsics (see above). the tables they are declared from are after it
SpirvIntrinsics :: struct {
   // a vector with each component converted to the component type of T, like cast does for a scalar (a float to an int truncates, an int to a smaller int wraps).
   // T and v have the same number of components, bool vectors are not converted. the body is the cpu implementation.
   #insert #run sprint(#string END
% :: ($T: Type, v: $V) -> T #modify { ok, message := VectorCastIsAllowed(T, V); return ok, message; } {
   r: T;
   to := cast(*type_of(r.x)) *r;
   from := cast(*type_of(v.x)) *v;
   for 0..size_of(T) / size_of(type_of(r.x)) - 1  to[it] = cast,no_check(type_of(r.x)) from[it];
   return r;
} @%
END, VECTOR_CAST_NAME, INTRINSIC_NOTE_NAME);

   // swizzle(v, "zyx") is v.zyx, swizzle(*v, "xz", value) is v.xz = value. the bodies are the cpu implementation.
   #insert #run sprint(#string END
%1 :: (v: $V, $components: string) -> $R #modify { ok, message, type := SwizzleIsAllowed(V, components, false); if (ok) R = type; return ok, message; } {
   result: R;
   #insert #run SwizzleBody(components, false);
   return result;
} @%2

%1 :: (v: *$V, $components: string, value: $R) #modify { ok, message, type := SwizzleIsAllowed(V, components, true); if (ok) R = type; return ok, message; } {
   copy := value; // jai can pass it by reference, it can be a part of v
   #insert #run SwizzleBody(components, true);
} @%2
END, SWIZZLE_NAME, INTRINSIC_NOTE_NAME);

   MeshPerVertex :: struct {
      position:   f32x4;
      pointSize:  f32;
   }

   // the builtins a mesh shader writes for each primitive (gl_MeshPrimitivesEXT). a fragment shader reads primitiveId as primitiveid
   MeshPerPrimitive :: struct {
      primitiveId:    s32;
      layer:          s32;
      viewportIndex:  s32;
      cullPrimitive:  bool;
   }

   // gl_MeshVerticesEXT, gl_MeshPrimitivesEXT
   #insert #run sprint("%: [] MeshPerVertex; @%", MESH_VERTICES_NAME, INTRINSIC_NOTE_NAME);
   #insert #run sprint("%: [] MeshPerPrimitive; @%", MESH_PRIMITIVES_NAME, INTRINSIC_NOTE_NAME);

   // the indices of the primitives a mesh shader outputs, see MESH_PRIMITIVE_INDICES
   #insert #run -> string {
      builder: String_Builder;
      for MESH_PRIMITIVE_INDICES  print_to_builder(*builder, "%: [] %; @%\n", it.name, it.typeName, INTRINSIC_NOTE_NAME);
      return builder_to_string(*builder);
   };

   // the descriptor heaps. an image or a sampler is images[index] or samplers[index]
   #insert #run sprint("%: [] __Image__; @%", IMAGE_HEAP_VARIABLE_NAME, INTRINSIC_NOTE_NAME);
   #insert #run sprint("%: [] __Sampler__; @%", SAMPLER_HEAP_VARIABLE_NAME, INTRINSIC_NOTE_NAME);

   #insert #run sprint("% :: (vertexCount: u32, primitiveCount: u32) {} @%", SET_MESH_OUTPUTS_NAME, INTRINSIC_NOTE_NAME); // SetMeshOutputsEXT

   // OpEmitMeshTasksEXT. ends the invocation, nothing after it runs. every invocation of a task shader has to reach it, in uniform control flow. it is undefined behaviour if one doesnt.
   // the group counts are taken from the first invocation of the workgroup. payload is the address of the @taskpayload variable, the mesh shader reads it from its own @taskpayload variable
   #insert #run sprint("% :: (groupCountX: u32, groupCountY: u32, groupCountZ: u32) { } @%", EMIT_MESH_TASKS_NAME, INTRINSIC_NOTE_NAME);
   #insert #run sprint("% :: (groupCountX: u32, groupCountY: u32, groupCountZ: u32, payload: *$T) { } @%", EMIT_MESH_TASKS_NAME, INTRINSIC_NOTE_NAME);

   // maybe rayFlags should be an enum. tho i never dealt with enums so im skipping it for now.
   // payload is the address of the payload variable.
   //          - apila, 07/09/26
   //
   // rayFlags is an enum now, RayFlags.
   //
   // tlas is the device address of the tlas, see GenerateTlasFromAddress.
   #insert #run sprint("% :: (tlas: u64, rayFlags: RayFlags, cullMask: u32, sbtOffset: u32, sbtStride: u32, missIndex: u32, rayOrigin: f32x3, rayTMin: f32, rayDirection: f32x3, rayTMax: f32, payload: *$T) { } @%", TRACE_RAY_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // the functions that take images or samplers, see RESOURCE_FUNCTIONS and IMAGE_ATOMICS
   #insert #run -> string {
      builder: String_Builder;

      // "uv: f32x2, lod: f32" is called with "uv, lod"
      ArgumentNames :: (parameters: string, names: *[..] string) {
         for parameter: split(parameters, ",") {
            found, name := split_from_left(parameter, #char ":");
            assert(found, "parameter: %", parameter);
            array_add(names, trim(name));
         }
      }

      // macroParameters are the parameters of the macro after the resources, they only differ from parameters in the $ of a constant
      Declare :: (builder: *String_Builder, name: string, resources: [] HeapResource, parameters: string, macroParameters: string, returnType: string) {
         intrinsicParameterList: [..] string;
         macroParameterList:     [..] string;
         callArguments:          [..] string;
         for resource: resources {
            resourceName, typeName, heap := GetHeapResourceInfo(resource);
            array_add(*intrinsicParameterList, sprint("%: %", resourceName, typeName));
            array_add(*macroParameterList, sprint("%Index: u32", resourceName));
            array_add(*callArguments, sprint("%.%[%Index]", INTRINSICS_VARIABLE_NAME, heap, resourceName));
         }

         if (parameters) {
            array_add(*intrinsicParameterList, parameters);
            array_add(*macroParameterList, macroParameters);
            ArgumentNames(parameters, *callArguments);
         }

         // ImageSample :: (image: __Image__, sampler: __Sampler__, uv: f32x2) -> f32x4 { result: f32x4; return result; } @intrinsic
         // ImageSample :: (imageIndex: u32, samplerIndex: u32, uv: f32x2) -> f32x4 #expand { return ImageSample(spirvIntrinsics.images[imageIndex], spirvIntrinsics.samplers[samplerIndex], uv); }
         call := sprint("%(%)", name, join(..callArguments, ", "));
         if (returnType) {
            print_to_builder(builder, "% :: (%) -> % { result: %; return result; } @%\n", name, join(..intrinsicParameterList, ", "), returnType, returnType, INTRINSIC_NOTE_NAME);
            print_to_builder(builder, "% :: (%) -> % #expand { return %; }\n", name, join(..macroParameterList, ", "), returnType, call);
         } else {
            print_to_builder(builder, "% :: (%) { } @%\n", name, join(..intrinsicParameterList, ", "), INTRINSIC_NOTE_NAME);
            print_to_builder(builder, "% :: (%) #expand { %; }\n", name, join(..macroParameterList, ", "), call);
         }
      }

      // the offset is a constant (see the texel offsets in RESOURCE_FUNCTIONS)
      for RESOURCE_FUNCTIONS  Declare(*builder, it.name, it.resources, it.parameters, replace(it.parameters, "offset:", "$offset:"), it.returnType);

      // the atomics on storage images, see IMAGE_ATOMICS. semantics has to be a constant, so the macro needs the $ to give it to the intrinsic as one
      for kind: IMAGE_ATOMIC_KINDS  for atomic: IMAGE_ATOMICS {
         for type: atomic.types {
            values := sprint("value: %, ", type);
            if (atomic.atomic == ATOMIC_LOAD_FUNCTION_NAME)              values = "";
            if (atomic.atomic == ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME)  values = sprint("comparator: %, value: %, ", type, type);

            coordinate      := GetImageCoordinateParameters(kind);
            parameters      := sprint("%, %semantics := MemorySemantics.Relaxed", coordinate, values);
            macroParameters := sprint("%, %$semantics := MemorySemantics.Relaxed", coordinate, values);
            Declare(*builder, GetImageAtomicName(atomic, kind), .[.Image], parameters, macroParameters, ifx atomic.atomic == ATOMIC_STORE_FUNCTION_NAME then "" else type);
         }
      }

      return builder_to_string(*builder);
   };

   // the builtin variables, see BUILTIN_VARIABLES
   #insert #run -> string {
      builder: String_Builder;
      for BUILTIN_VARIABLES  print_to_builder(*builder, "%: %; @%\n", it.name, it.typeName, INTRINSIC_NOTE_NAME);
      return builder_to_string(*builder);
   };

   // the math intrinsics and the subgroup intrinsics. see MATH_INTRINSICS and SUBGROUP_INTRINSICS
   // the bodies of the math intrinsics are the cpu implementations (see cpu.jai). the subgroup ones only exist on the gpu
   #insert #run -> string {
      builder: String_Builder;

      DeclareOverloads :: (builder: *String_Builder, name: string, signatures: [] MathIntrinsicSignature, cpu: bool) {
         for signature: signatures {
            for type: signature.types {
               header, returnType := ExpandSignature(signature.signature, type);

               // the Math module has this overload, it is the intrinsic (see MATH_MODULE_INTRINSICS)
               if (IsMathModuleOverload(name, type)) continue;

               body := ifx cpu then MathIntrinsicCpuBody(name, header) else tprint("r: %; return r;", returnType);
               print_to_builder(builder, "% :: % { % } @%\n", name, header, body, INTRINSIC_NOTE_NAME);
            }
         }
      }

      for MATH_INTRINSICS      DeclareOverloads(*builder, it.name, it.signatures, true);
      for SUBGROUP_INTRINSICS  DeclareOverloads(*builder, it.name, it.signatures, false);

      return builder_to_string(*builder);
   };

   // the functions of a ray query, see RAY_QUERY_INTRINSICS
   #insert #run -> string {
      builder: String_Builder;
      for RAY_QUERY_INTRINSICS {
         returnIndex := find_index_from_right(it.signature, "-> ");
         if (returnIndex == -1) {
            print_to_builder(*builder, "% :: % { } @%\n", it.name, it.signature, INTRINSIC_NOTE_NAME);
         } else {
            returnType := slice(it.signature, returnIndex + 3, it.signature.count - returnIndex - 3);
            print_to_builder(*builder, "% :: % { r: %; return r; } @%\n", it.name, it.signature, returnType, INTRINSIC_NOTE_NAME);
         }
      }
      return builder_to_string(*builder);
   };

   // the functions of a hit object, see HIT_OBJECT_INTRINSICS
   #insert #run -> string {
      builder: String_Builder;
      for HIT_OBJECT_INTRINSICS {
         returnIndex := find_index_from_right(it.signature, "-> ");
         if (returnIndex == -1) {
            print_to_builder(*builder, "% :: % { } @%\n", it.name, it.signature, INTRINSIC_NOTE_NAME);
         } else {
            returnType := slice(it.signature, returnIndex + 3, it.signature.count - returnIndex - 3);
            print_to_builder(*builder, "% :: % { r: %; return r; } @%\n", it.name, it.signature, returnType, INTRINSIC_NOTE_NAME);
         }
      }
      return builder_to_string(*builder);
   };

   // the invocation doesnt write its outputs, but it keeps running as a helper invocation so the derivatives of the others stay valid (like discard in hlsl)
   #insert #run sprint("% :: () { } @%", DISCARD_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // waits for all the invocations of the workgroup, and makes the writes to memory (buffers, images and workgroup variables) before it visible to them
   #insert #run sprint("% :: () { } @%", WORKGROUP_BARRIER_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // waits for all the invocations of the subgroup, and makes the writes to memory (buffers, images and workgroup variables) before it visible to them
   #insert #run sprint("% :: () { } @%", SUBGROUP_BARRIER_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // a 64 bit counter that goes up with time (SPV_KHR_shader_clock). the difference of two reads is a cost, not a time in seconds.
   // the subgroup clock is only comparable within the same subgroup (the start and the end of a shader). the device clock is comparable across the whole device, vulkan support for it is optional.
   // on the cpu they are the monotonic time in nanoseconds
   #insert #run sprint("% :: () -> u64 { return cast(u64) to_nanoseconds(current_time_monotonic()); } @%", SUBGROUP_CLOCK_FUNCTION_NAME, INTRINSIC_NOTE_NAME);
   #insert #run sprint("% :: () -> u64 { return cast(u64) to_nanoseconds(current_time_monotonic()); } @%", DEVICE_CLOCK_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // any hit shaders: the hit is ignored / the ray stops here. both end the shader
   #insert #run sprint("% :: () { } @%", IGNORE_INTERSECTION_FUNCTION_NAME, INTRINSIC_NOTE_NAME);
   #insert #run sprint("% :: () { } @%", TERMINATE_RAY_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // intersection shaders: reports a hit at hitT (what the hit attribute variable has is given to the hit shaders). returns true if the hit is accepted
   #insert #run sprint("% :: (hitT: f32, hitKind: u32) -> bool { r: bool; return r; } @%", REPORT_INTERSECTION_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // prints like jai's print: % is the next argument, %1 %2... an argument by its position, \% is a % sign. the format must be a constant string.
   // it is DebugPrintf of NonSemantic.DebugPrintf, the validation layers print it. the printf specifier of an argument comes from its type. on the cpu it is print.
   #insert #run sprint("% :: (format: string, args: .. Any) { print(format, ..args); } @%", DEBUG_PRINT_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // runs the callable shader at sbtIndex of the shader binding table. data is the address of a @callabledata variable, the callable shader gets it as its @callabledatain variable
   #insert #run sprint("% :: (sbtIndex: u32, data: *$T) { } @%", EXECUTE_CALLABLE_FUNCTION_NAME, INTRINSIC_NOTE_NAME);

   // atomics on a pointer to buffer memory or to a workgroup variable (integers, and f32 f64 for load store add min max exchange). they return the value that was there before.
   // the scope is the device for buffer memory and the workgroup for workgroup variables. the bodies are the cpu implementations (see cpu.jai), they ignore semantics
   #insert #run -> string {
      builder: String_Builder;

      TYPES :: string.["s32", "u32", "s64", "u64"];
      FUNCTIONS :: string.[ATOMIC_ADD_FUNCTION_NAME, ATOMIC_MIN_FUNCTION_NAME, ATOMIC_MAX_FUNCTION_NAME, ATOMIC_AND_FUNCTION_NAME, ATOMIC_OR_FUNCTION_NAME, ATOMIC_XOR_FUNCTION_NAME, ATOMIC_EXCHANGE_FUNCTION_NAME];

      // reads and writes the value without a data race. they are on every type, floats too
      ALL_TYPES :: string.["s32", "u32", "s64", "u64", "f32", "f64"];
      for type: ALL_TYPES {
         print_to_builder(*builder, "% :: (pointer: *%, semantics := MemorySemantics.Relaxed) -> % { % } @%\n", ATOMIC_LOAD_FUNCTION_NAME, type, type, AtomicCpuBody(ATOMIC_LOAD_FUNCTION_NAME), INTRINSIC_NOTE_NAME);
         print_to_builder(*builder, "% :: (pointer: *%, value: %, semantics := MemorySemantics.Relaxed) { % } @%\n", ATOMIC_STORE_FUNCTION_NAME, type, type, AtomicCpuBody(ATOMIC_STORE_FUNCTION_NAME), INTRINSIC_NOTE_NAME);
      }

      for type: TYPES {
         for name: FUNCTIONS {
            print_to_builder(*builder, "% :: (pointer: *%, value: %, semantics := MemorySemantics.Relaxed) -> % { % } @%\n", name, type, type, type, AtomicCpuBody(name), INTRINSIC_NOTE_NAME);
         }

         // stores value if the value at pointer is comparator. semantics is for when it stores, when it doesnt it is semantics without Release
         print_to_builder(*builder, "% :: (pointer: *%, comparator: %, value: %, semantics := MemorySemantics.Relaxed) -> % { % } @%\n", ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME, type, type, type, type, AtomicCpuBody(ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME), INTRINSIC_NOTE_NAME);
      }

      // floats only have add, min, max (SPV_EXT_shader_atomic_float_add, SPV_EXT_shader_atomic_float_min_max) and exchange. there is no float compare exchange in spirv. load and store are declared above
      FLOAT_TYPES :: string.["f32", "f64"];
      FLOAT_FUNCTIONS :: string.[ATOMIC_ADD_FUNCTION_NAME, ATOMIC_MIN_FUNCTION_NAME, ATOMIC_MAX_FUNCTION_NAME, ATOMIC_EXCHANGE_FUNCTION_NAME];

      for type: FLOAT_TYPES {
         for name: FLOAT_FUNCTIONS {
            print_to_builder(*builder, "% :: (pointer: *%, value: %, semantics := MemorySemantics.Relaxed) -> % { % } @%\n", name, type, type, type, AtomicCpuBody(name), INTRINSIC_NOTE_NAME);
         }
      }

      return builder_to_string(*builder);
   };
}

// ^^^^^^ intrinsics ^^^^^^^^^

// the indices of the primitives a mesh shader outputs. the one of the topology of the shader is used (@points, @lines, @triangles)
MeshPrimitiveIndices :: struct {
   topology:   PrimitiveTopology;
   name:       string;
   typeName:   string;
   builtIn:    SpvBuiltIn;
}

MESH_PRIMITIVE_INDICES :: MeshPrimitiveIndices.[
   .{ .Points,    "meshpoints",     "s32",   .PrimitivePointIndicesEXT    }, // gl_PrimitivePointIndicesEXT
   .{ .Lines,     "meshlines",      "s32x2", .PrimitiveLineIndicesEXT     }, // gl_PrimitiveLineIndicesEXT
   .{ .Triangles, MESH_TRIANGLES_NAME, "s32x3", .PrimitiveTriangleIndicesEXT }, // gl_PrimitiveTriangleIndicesEXT
];

// the resources a function can take, see RESOURCE_FUNCTIONS
HeapResource :: enum u8 {
   Image;
   Sampler;
}

ResourceFunction :: struct {
   name:          string;
   resources:     [] HeapResource; // the first parameters
   parameters:    string;          // the parameters after the resources
   returnType:    string;          // empty if the function doesnt return anything
   kind:          ImageKind;       // the image the function uses (its OpTypeImage), see GenerateImageFunction
   operation:     ImageOperation;  // what the function does
}

ImageKind :: enum u8 {
   _1D;
   _2D;
   _3D;
   Cube;
   Array;   // 2D array. the coordinate is the uv and the layer. a storage image that is a cube map is one of these, the faces are its layers
   CubeArray;
   MS;      // multisampled 2D (MS = 1). it has no mips, a fetch reads one sample of a texel
}

ImageOperation :: enum u8 {
   Sample;        // the lod is implicit, only in fragment shaders
   SampleLod;
   SampleBias;    // the lod is implicit, only in fragment shaders
   SampleGrad;
   Gather;
   Compare;       // depth compare. the lod is implicit, only in fragment shaders
   CompareLod;
   CompareGather; // the 4 results of the depth compare
   QueryLod;      // the lod that Sample would use, only in fragment shaders
   Fetch;         // a texel of a sampled image (no sampler)
   Size;
   Levels;
   Samples;       // the number of samples of a multisampled image
   Read;          // storage images
   StorageSize;
   Write;         // ImageWrite, see GenerateImageWrite
}

//
// the functions that take images or samplers. each one is declared twice:
//    the intrinsic, it takes the resources:            ImageSample :: (image: __Image__, sampler: __Sampler__, uv: f32x2) -> f32x4
//    a macro that takes their indices in the heaps:    ImageSample :: (imageIndex: u32, samplerIndex: u32, uv: f32x2) -> f32x4 #expand { return ImageSample(spirvIntrinsics.images[imageIndex], spirvIntrinsics.samplers[samplerIndex], uv); }
// it is a macro so the heap accesses are the arguments of the intrinsic (the type of an image is decided by how it is used, see accessChainBaseArrayElementTypeIfImageHeap).
// the indices are u32 like spirv wants them, a signed index has to be cast.
//
// the return type cant choose an overload, so the functions that only differ in it have the type of the components at the end of the name: ImageReads32 returns s32x4. without a type it is f32.
//
RESOURCE_FUNCTIONS :: ResourceFunction.[
   // the names are the ones of spirv (without the Op), but spirv has one instruction for the kinds of images and for Lod, Bias and Grad.
   // each sampling function corresponds to sampling of one single OpTypeImage. the component of gather must be a constant.
   // the s32 and u32 functions are for _SINT and _UINT images. the type has to match the format of the image, otherwise the texel is undefined. the compiler cant check it.
   // ImageDrefGather compares the 4 texels that ImageGather would give with the reference, each result is 0 or 1.
   // ImageQueryLod: x is the mip level ImageSample would use (between two levels if the sampler blends them), y is the lod before it is clamped to the levels that exist.
   .{ IMAGE_SAMPLE_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2",                           "f32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_LOD_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, lod: f32",                 "f32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_FUNCTION_NAME,  .[.Image, .Sampler], "uv: f32x2, lod: f32",                 "s32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, lod: f32",                 "u32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_INT_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2",                           "s32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_UINT_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2",                           "u32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, bias: f32",                "f32x4", ._2D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, ddx: f32x2, ddy: f32x2",   "f32x4", ._2D, .SampleGrad },
   .{ IMAGE_GATHER_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2, component: s32",           "f32x4", ._2D, .Gather },
   .{ IMAGE_GATHER_INT_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, component: s32",           "s32x4", ._2D, .Gather },
   .{ IMAGE_GATHER_UINT_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, component: s32",           "u32x4", ._2D, .Gather },
   .{ IMAGE_SAMPLE_DREF_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, reference: f32",           "f32",   ._2D, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, reference: f32, lod: f32", "f32",   ._2D, .CompareLod },
   .{ IMAGE_DREF_GATHER_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, reference: f32",           "f32x4", ._2D, .CompareGather },
   .{ IMAGE_QUERY_LOD_FUNCTION_NAME,       .[.Image, .Sampler], "uv: f32x2",                           "f32x2", ._2D, .QueryLod },

   // sampled images without a sampler
   .{ IMAGE_FETCH_FUNCTION_NAME,          .[.Image], "coordinate: s32x2, lod: s32",     "f32x4", ._2D, .Fetch },
   .{ IMAGE_FETCH_INT_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, lod: s32",     "s32x4", ._2D, .Fetch },
   .{ IMAGE_FETCH_UINT_FUNCTION_NAME,     .[.Image], "coordinate: s32x2, lod: s32",     "u32x4", ._2D, .Fetch },
   .{ IMAGE_QUERY_SIZE_LOD_FUNCTION_NAME, .[.Image], "lod: s32",                        "s32x2", ._2D, .Size },
   .{ IMAGE_QUERY_LEVELS_FUNCTION_NAME,   .[.Image], "",                                "s32",   ._2D, .Levels },

   // 1D: the name of the 2D function + 1D
   .{ IMAGE_SAMPLE_1D_FUNCTION_NAME,            .[.Image, .Sampler], "u: f32", "f32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_LOD_1D_FUNCTION_NAME,        .[.Image, .Sampler], "u: f32, lod: f32", "f32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_1D_FUNCTION_NAME,    .[.Image, .Sampler], "u: f32, lod: f32", "s32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_1D_FUNCTION_NAME,   .[.Image, .Sampler], "u: f32, lod: f32", "u32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_INT_1D_FUNCTION_NAME,        .[.Image, .Sampler], "u: f32", "s32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_UINT_1D_FUNCTION_NAME,       .[.Image, .Sampler], "u: f32", "u32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_1D_FUNCTION_NAME,       .[.Image, .Sampler], "u: f32, bias: f32", "f32x4", ._1D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_1D_FUNCTION_NAME,       .[.Image, .Sampler], "u: f32, ddx: f32, ddy: f32", "f32x4", ._1D, .SampleGrad },
   .{ IMAGE_QUERY_LOD_1D_FUNCTION_NAME,         .[.Image, .Sampler], "u: f32", "f32x2", ._1D, .QueryLod },
   .{ IMAGE_FETCH_1D_FUNCTION_NAME,             .[.Image], "coordinate: s32, lod: s32", "f32x4", ._1D, .Fetch },
   .{ IMAGE_FETCH_INT_1D_FUNCTION_NAME,         .[.Image], "coordinate: s32, lod: s32", "s32x4", ._1D, .Fetch },
   .{ IMAGE_FETCH_UINT_1D_FUNCTION_NAME,        .[.Image], "coordinate: s32, lod: s32", "u32x4", ._1D, .Fetch },
   .{ IMAGE_QUERY_SIZE_LOD_1D_FUNCTION_NAME,    .[.Image], "lod: s32", "s32", ._1D, .Size },
   .{ IMAGE_QUERY_LEVELS_1D_FUNCTION_NAME,      .[.Image], "", "s32", ._1D, .Levels },

   // 3D: the name of the 2D function + 3D
   .{ IMAGE_SAMPLE_3D_FUNCTION_NAME,         .[.Image, .Sampler], "uvw: f32x3",                          "f32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_LOD_3D_FUNCTION_NAME,     .[.Image, .Sampler], "uvw: f32x3, lod: f32",                "f32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_3D_FUNCTION_NAME, .[.Image, .Sampler], "uvw: f32x3, lod: f32",                "s32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_3D_FUNCTION_NAME, .[.Image, .Sampler], "uvw: f32x3, lod: f32",                "u32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_INT_3D_FUNCTION_NAME,        .[.Image, .Sampler], "uvw: f32x3", "s32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_UINT_3D_FUNCTION_NAME,       .[.Image, .Sampler], "uvw: f32x3", "u32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_3D_FUNCTION_NAME,    .[.Image, .Sampler], "uvw: f32x3, bias: f32",               "f32x4", ._3D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_3D_FUNCTION_NAME,    .[.Image, .Sampler], "uvw: f32x3, ddx: f32x3, ddy: f32x3",  "f32x4", ._3D, .SampleGrad },
   .{ IMAGE_QUERY_LOD_3D_FUNCTION_NAME,      .[.Image, .Sampler], "uvw: f32x3",                          "f32x2", ._3D, .QueryLod },
   .{ IMAGE_FETCH_3D_FUNCTION_NAME,          .[.Image], "coordinate: s32x3, lod: s32",                   "f32x4", ._3D, .Fetch },
   .{ IMAGE_FETCH_INT_3D_FUNCTION_NAME,         .[.Image], "coordinate: s32x3, lod: s32", "s32x4", ._3D, .Fetch },
   .{ IMAGE_FETCH_UINT_3D_FUNCTION_NAME,        .[.Image], "coordinate: s32x3, lod: s32", "u32x4", ._3D, .Fetch },
   .{ IMAGE_QUERY_SIZE_LOD_3D_FUNCTION_NAME, .[.Image], "lod: s32",                                      "s32x3", ._3D, .Size },
   .{ IMAGE_QUERY_LEVELS_3D_FUNCTION_NAME,   .[.Image], "",                                              "s32",   ._3D, .Levels },

   // cube: the name of the 2D function + Cube
   .{ IMAGE_SAMPLE_CUBE_FUNCTION_NAME,          .[.Image, .Sampler], "direction: f32x3",                           "f32x4", .Cube, .Sample },
   .{ IMAGE_SAMPLE_LOD_CUBE_FUNCTION_NAME,      .[.Image, .Sampler], "direction: f32x3, lod: f32",                 "f32x4", .Cube, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_CUBE_FUNCTION_NAME,  .[.Image, .Sampler], "direction: f32x3, lod: f32",                 "s32x4", .Cube, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_CUBE_FUNCTION_NAME, .[.Image, .Sampler], "direction: f32x3, lod: f32",                 "u32x4", .Cube, .SampleLod },
   .{ IMAGE_SAMPLE_INT_CUBE_FUNCTION_NAME,      .[.Image, .Sampler], "direction: f32x3", "s32x4", .Cube, .Sample },
   .{ IMAGE_SAMPLE_UINT_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3", "u32x4", .Cube, .Sample },
   .{ IMAGE_SAMPLE_BIAS_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, bias: f32",                "f32x4", .Cube, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, ddx: f32x3, ddy: f32x3",   "f32x4", .Cube, .SampleGrad },
   .{ IMAGE_GATHER_CUBE_FUNCTION_NAME,          .[.Image, .Sampler], "direction: f32x3, component: s32",           "f32x4", .Cube, .Gather },
   .{ IMAGE_GATHER_INT_CUBE_FUNCTION_NAME,      .[.Image, .Sampler], "direction: f32x3, component: s32",           "s32x4", .Cube, .Gather },
   .{ IMAGE_GATHER_UINT_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, component: s32",           "u32x4", .Cube, .Gather },
   .{ IMAGE_SAMPLE_DREF_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, reference: f32",           "f32",   .Cube, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_CUBE_FUNCTION_NAME, .[.Image, .Sampler], "direction: f32x3, reference: f32, lod: f32", "f32",   .Cube, .CompareLod },
   .{ IMAGE_DREF_GATHER_CUBE_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, reference: f32",           "f32x4", .Cube, .CompareGather },
   .{ IMAGE_QUERY_LOD_CUBE_FUNCTION_NAME,       .[.Image, .Sampler], "direction: f32x3",                           "f32x2", .Cube, .QueryLod },
   .{ IMAGE_QUERY_SIZE_LOD_CUBE_FUNCTION_NAME,  .[.Image], "lod: s32",                                             "s32x2", .Cube, .Size },
   .{ IMAGE_QUERY_LEVELS_CUBE_FUNCTION_NAME,    .[.Image], "",                                                     "s32",   .Cube, .Levels },

   // 2D array: the name of the 2D function + Array. the layer is after the uv (ImageQueryLodArray doesnt take it, every layer has the same lod)
   .{ IMAGE_SAMPLE_ARRAY_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2, layer: f32",                           "f32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_LOD_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32",                 "f32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_ARRAY_FUNCTION_NAME,  .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32",                 "s32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32",                 "u32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_INT_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32", "s32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_UINT_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "uv: f32x2, layer: f32", "u32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_BIAS_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, bias: f32",                "f32x4", .Array, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, ddx: f32x2, ddy: f32x2",   "f32x4", .Array, .SampleGrad },
   .{ IMAGE_GATHER_ARRAY_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32",           "f32x4", .Array, .Gather },
   .{ IMAGE_GATHER_INT_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32",           "s32x4", .Array, .Gather },
   .{ IMAGE_GATHER_UINT_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32",           "u32x4", .Array, .Gather },
   .{ IMAGE_SAMPLE_DREF_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32",           "f32",   .Array, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32, lod: f32", "f32",   .Array, .CompareLod },
   .{ IMAGE_DREF_GATHER_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32",           "f32x4", .Array, .CompareGather },
   .{ IMAGE_QUERY_LOD_ARRAY_FUNCTION_NAME,       .[.Image, .Sampler], "uv: f32x2",                                       "f32x2", .Array, .QueryLod },
   .{ IMAGE_FETCH_ARRAY_FUNCTION_NAME,           .[.Image], "coordinate: s32x2, layer: s32, lod: s32",                   "f32x4", .Array, .Fetch },
   .{ IMAGE_FETCH_INT_ARRAY_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, layer: s32, lod: s32", "s32x4", .Array, .Fetch },
   .{ IMAGE_FETCH_UINT_ARRAY_FUNCTION_NAME,     .[.Image], "coordinate: s32x2, layer: s32, lod: s32", "u32x4", .Array, .Fetch },
   .{ IMAGE_QUERY_SIZE_LOD_ARRAY_FUNCTION_NAME,  .[.Image], "lod: s32",                                                  "s32x3", .Array, .Size },
   .{ IMAGE_QUERY_LEVELS_ARRAY_FUNCTION_NAME,    .[.Image], "",                                                          "s32",   .Array, .Levels },

   // cube array: the name of the 2D function + CubeArray. the layer is the index of the cube, not of the face. the device needs imageCubeArray
   .{ IMAGE_SAMPLE_CUBE_ARRAY_FUNCTION_NAME,         .[.Image, .Sampler], "direction: f32x3, layer: f32", "f32x4", .CubeArray, .Sample },
   .{ IMAGE_SAMPLE_LOD_CUBE_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, layer: f32, lod: f32", "f32x4", .CubeArray, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_INT_CUBE_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "direction: f32x3, layer: f32, lod: f32", "s32x4", .CubeArray, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_UINT_CUBE_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "direction: f32x3, layer: f32, lod: f32", "u32x4", .CubeArray, .SampleLod },
   .{ IMAGE_SAMPLE_INT_CUBE_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, layer: f32", "s32x4", .CubeArray, .Sample },
   .{ IMAGE_SAMPLE_UINT_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32", "u32x4", .CubeArray, .Sample },
   .{ IMAGE_SAMPLE_BIAS_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32, bias: f32", "f32x4", .CubeArray, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32, ddx: f32x3, ddy: f32x3", "f32x4", .CubeArray, .SampleGrad },
   .{ IMAGE_GATHER_CUBE_ARRAY_FUNCTION_NAME,         .[.Image, .Sampler], "direction: f32x3, layer: f32, component: s32", "f32x4", .CubeArray, .Gather },
   .{ IMAGE_GATHER_INT_CUBE_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "direction: f32x3, layer: f32, component: s32", "s32x4", .CubeArray, .Gather },
   .{ IMAGE_GATHER_UINT_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32, component: s32", "u32x4", .CubeArray, .Gather },
   .{ IMAGE_SAMPLE_DREF_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32, reference: f32", "f32", .CubeArray, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_CUBE_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "direction: f32x3, layer: f32, reference: f32, lod: f32", "f32", .CubeArray, .CompareLod },
   .{ IMAGE_DREF_GATHER_CUBE_ARRAY_FUNCTION_NAME,    .[.Image, .Sampler], "direction: f32x3, layer: f32, reference: f32", "f32x4", .CubeArray, .CompareGather },
   .{ IMAGE_QUERY_LOD_CUBE_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "direction: f32x3", "f32x2", .CubeArray, .QueryLod },
   .{ IMAGE_QUERY_SIZE_LOD_CUBE_ARRAY_FUNCTION_NAME, .[.Image], "lod: s32", "s32x3", .CubeArray, .Size },
   .{ IMAGE_QUERY_LEVELS_CUBE_ARRAY_FUNCTION_NAME,   .[.Image], "", "s32", .CubeArray, .Levels },

   // texel offsets: Offset before the kind (ImageSampleLodOffset3D). they read the texels that are offset away from the ones that the function without Offset reads.
   // the offset is in texels of the mip level that is sampled, it must be a constant and every gpu supports -8 to 7. spirv doesnt allow it on cubes. ImageFetch doesnt need it, it can be added to the coordinate.
   //    ImageSampleLodOffset(images[i], samplers[s], uv, 0, .{ 1, 0 })   // the texel on the right
   .{ IMAGE_SAMPLE_OFFSET_FUNCTION_NAME,                .[.Image, .Sampler], "uv: f32x2, offset: s32x2",                                       "f32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_LOD_OFFSET_FUNCTION_NAME,            .[.Image, .Sampler], "uv: f32x2, lod: f32, offset: s32x2",                             "f32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_INT_FUNCTION_NAME,        .[.Image, .Sampler], "uv: f32x2, lod: f32, offset: s32x2",                             "s32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_UINT_FUNCTION_NAME,       .[.Image, .Sampler], "uv: f32x2, lod: f32, offset: s32x2",                             "u32x4", ._2D, .SampleLod },
   .{ IMAGE_SAMPLE_OFFSET_INT_FUNCTION_NAME,            .[.Image, .Sampler], "uv: f32x2, offset: s32x2",                                       "s32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_OFFSET_UINT_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, offset: s32x2",                                       "u32x4", ._2D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_OFFSET_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, bias: f32, offset: s32x2",                            "f32x4", ._2D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_OFFSET_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, ddx: f32x2, ddy: f32x2, offset: s32x2",               "f32x4", ._2D, .SampleGrad },
   .{ IMAGE_GATHER_OFFSET_FUNCTION_NAME,                .[.Image, .Sampler], "uv: f32x2, component: s32, offset: s32x2",                       "f32x4", ._2D, .Gather },
   .{ IMAGE_GATHER_OFFSET_INT_FUNCTION_NAME,            .[.Image, .Sampler], "uv: f32x2, component: s32, offset: s32x2",                       "s32x4", ._2D, .Gather },
   .{ IMAGE_GATHER_OFFSET_UINT_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, component: s32, offset: s32x2",                       "u32x4", ._2D, .Gather },
   .{ IMAGE_SAMPLE_DREF_OFFSET_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, reference: f32, offset: s32x2",                       "f32",   ._2D, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_OFFSET_FUNCTION_NAME,       .[.Image, .Sampler], "uv: f32x2, reference: f32, lod: f32, offset: s32x2",             "f32",   ._2D, .CompareLod },
   .{ IMAGE_DREF_GATHER_OFFSET_FUNCTION_NAME,           .[.Image, .Sampler], "uv: f32x2, reference: f32, offset: s32x2",                       "f32x4", ._2D, .CompareGather },

   .{ IMAGE_SAMPLE_OFFSET_1D_FUNCTION_NAME,             .[.Image, .Sampler], "u: f32, offset: s32",                                            "f32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_LOD_OFFSET_1D_FUNCTION_NAME,         .[.Image, .Sampler], "u: f32, lod: f32, offset: s32",                                  "f32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_INT_1D_FUNCTION_NAME,     .[.Image, .Sampler], "u: f32, lod: f32, offset: s32",                                  "s32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_UINT_1D_FUNCTION_NAME,    .[.Image, .Sampler], "u: f32, lod: f32, offset: s32",                                  "u32x4", ._1D, .SampleLod },
   .{ IMAGE_SAMPLE_OFFSET_INT_1D_FUNCTION_NAME,         .[.Image, .Sampler], "u: f32, offset: s32",                                            "s32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_OFFSET_UINT_1D_FUNCTION_NAME,        .[.Image, .Sampler], "u: f32, offset: s32",                                            "u32x4", ._1D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_OFFSET_1D_FUNCTION_NAME,        .[.Image, .Sampler], "u: f32, bias: f32, offset: s32",                                 "f32x4", ._1D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_OFFSET_1D_FUNCTION_NAME,        .[.Image, .Sampler], "u: f32, ddx: f32, ddy: f32, offset: s32",                        "f32x4", ._1D, .SampleGrad },

   .{ IMAGE_SAMPLE_OFFSET_3D_FUNCTION_NAME,             .[.Image, .Sampler], "uvw: f32x3, offset: s32x3",                                      "f32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_LOD_OFFSET_3D_FUNCTION_NAME,         .[.Image, .Sampler], "uvw: f32x3, lod: f32, offset: s32x3",                            "f32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_INT_3D_FUNCTION_NAME,     .[.Image, .Sampler], "uvw: f32x3, lod: f32, offset: s32x3",                            "s32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_UINT_3D_FUNCTION_NAME,    .[.Image, .Sampler], "uvw: f32x3, lod: f32, offset: s32x3",                            "u32x4", ._3D, .SampleLod },
   .{ IMAGE_SAMPLE_OFFSET_INT_3D_FUNCTION_NAME,         .[.Image, .Sampler], "uvw: f32x3, offset: s32x3",                                      "s32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_OFFSET_UINT_3D_FUNCTION_NAME,        .[.Image, .Sampler], "uvw: f32x3, offset: s32x3",                                      "u32x4", ._3D, .Sample },
   .{ IMAGE_SAMPLE_BIAS_OFFSET_3D_FUNCTION_NAME,        .[.Image, .Sampler], "uvw: f32x3, bias: f32, offset: s32x3",                           "f32x4", ._3D, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_OFFSET_3D_FUNCTION_NAME,        .[.Image, .Sampler], "uvw: f32x3, ddx: f32x3, ddy: f32x3, offset: s32x3",              "f32x4", ._3D, .SampleGrad },

   .{ IMAGE_SAMPLE_OFFSET_ARRAY_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2, layer: f32, offset: s32x2",                           "f32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_LOD_OFFSET_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32, offset: s32x2",                 "f32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_INT_ARRAY_FUNCTION_NAME,  .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32, offset: s32x2",                 "s32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_LOD_OFFSET_UINT_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, layer: f32, lod: f32, offset: s32x2",                 "u32x4", .Array, .SampleLod },
   .{ IMAGE_SAMPLE_OFFSET_INT_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, layer: f32, offset: s32x2",                           "s32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_OFFSET_UINT_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, offset: s32x2",                           "u32x4", .Array, .Sample },
   .{ IMAGE_SAMPLE_BIAS_OFFSET_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, bias: f32, offset: s32x2",                "f32x4", .Array, .SampleBias },
   .{ IMAGE_SAMPLE_GRAD_OFFSET_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, ddx: f32x2, ddy: f32x2, offset: s32x2",   "f32x4", .Array, .SampleGrad },
   .{ IMAGE_GATHER_OFFSET_ARRAY_FUNCTION_NAME,          .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32, offset: s32x2",           "f32x4", .Array, .Gather },
   .{ IMAGE_GATHER_OFFSET_INT_ARRAY_FUNCTION_NAME,      .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32, offset: s32x2",           "s32x4", .Array, .Gather },
   .{ IMAGE_GATHER_OFFSET_UINT_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, component: s32, offset: s32x2",           "u32x4", .Array, .Gather },
   .{ IMAGE_SAMPLE_DREF_OFFSET_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32, offset: s32x2",           "f32",   .Array, .Compare },
   .{ IMAGE_SAMPLE_DREF_LOD_OFFSET_ARRAY_FUNCTION_NAME, .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32, lod: f32, offset: s32x2", "f32",   .Array, .CompareLod },
   .{ IMAGE_DREF_GATHER_OFFSET_ARRAY_FUNCTION_NAME,     .[.Image, .Sampler], "uv: f32x2, layer: f32, reference: f32, offset: s32x2",           "f32x4", .Array, .CompareGather },

   // multisampled 2D: the name of the 2D function + MS (before the type: ImageFetchMSs32). the sample index takes the place of the lod
   .{ IMAGE_FETCH_MS_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, sample: s32",  "f32x4", .MS, .Fetch },
   .{ IMAGE_FETCH_INT_MS_FUNCTION_NAME,  .[.Image], "coordinate: s32x2, sample: s32",  "s32x4", .MS, .Fetch },
   .{ IMAGE_FETCH_UINT_MS_FUNCTION_NAME, .[.Image], "coordinate: s32x2, sample: s32",  "u32x4", .MS, .Fetch },
   .{ IMAGE_QUERY_SIZE_MS_FUNCTION_NAME, .[.Image], "",                                "s32x2", .MS, .Size },      // no lod, multisampled images have no mips
   .{ IMAGE_QUERY_SAMPLES_FUNCTION_NAME, .[.Image], "",                                "s32",   .MS, .Samples },

   // storage images. overloads determine the type of some stuff: the type of the texel of ImageWrite determines the sampled type of OpTypeImage.
   // the type has to match the format of the image: f32x4 for float and normalized formats, s32x4 for _SINT, u32x4 for _UINT. the compiler cant check it.
   .{ IMAGE_WRITE_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, texel: f32x4", "",      ._2D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, texel: s32x4", "",      ._2D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,      .[.Image], "coordinate: s32x2, texel: u32x4", "",      ._2D, .Write },
   .{ IMAGE_READ_FUNCTION_NAME,       .[.Image], "coordinate: s32x2",               "f32x4", ._2D, .Read },
   .{ IMAGE_READ_INT_FUNCTION_NAME,   .[.Image], "coordinate: s32x2",               "s32x4", ._2D, .Read },
   .{ IMAGE_READ_UINT_FUNCTION_NAME,  .[.Image], "coordinate: s32x2",               "u32x4", ._2D, .Read },
   .{ IMAGE_QUERY_SIZE_FUNCTION_NAME, .[.Image], "",                                "s32x2", ._2D, .StorageSize },

   // storage images that are 1D, 3D or a 2D array. for 1D, 2D and 3D reading, writing and the atomics are overloads, the type of the coordinate decides the kind of the image (see GetStorageImageKind).
   // the coordinate of a 2D array has the same type as the one of a 2D image, so those have Array in their name. the size doesnt have a coordinate, so it always has the kind in its name.
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32, texel: f32x4", "", ._1D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32, texel: s32x4", "", ._1D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32, texel: u32x4", "", ._1D, .Write },
   .{ IMAGE_READ_FUNCTION_NAME,         .[.Image], "coordinate: s32", "f32x4", ._1D, .Read },
   .{ IMAGE_READ_INT_FUNCTION_NAME,     .[.Image], "coordinate: s32", "s32x4", ._1D, .Read },
   .{ IMAGE_READ_UINT_FUNCTION_NAME,    .[.Image], "coordinate: s32", "u32x4", ._1D, .Read },
   .{ IMAGE_QUERY_SIZE_1D_FUNCTION_NAME,        .[.Image], "", "s32", ._1D, .StorageSize },
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32x3, texel: f32x4", "", ._3D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32x3, texel: s32x4", "", ._3D, .Write },
   .{ IMAGE_WRITE_FUNCTION_NAME,        .[.Image], "coordinate: s32x3, texel: u32x4", "", ._3D, .Write },
   .{ IMAGE_READ_FUNCTION_NAME,         .[.Image], "coordinate: s32x3", "f32x4", ._3D, .Read },
   .{ IMAGE_READ_INT_FUNCTION_NAME,     .[.Image], "coordinate: s32x3", "s32x4", ._3D, .Read },
   .{ IMAGE_READ_UINT_FUNCTION_NAME,    .[.Image], "coordinate: s32x3", "u32x4", ._3D, .Read },
   .{ IMAGE_QUERY_SIZE_3D_FUNCTION_NAME,        .[.Image], "", "s32x3", ._3D, .StorageSize },
   .{ IMAGE_WRITE_ARRAY_FUNCTION_NAME,       .[.Image], "coordinate: s32x2, layer: s32, texel: f32x4", "", .Array, .Write },
   .{ IMAGE_WRITE_ARRAY_FUNCTION_NAME,       .[.Image], "coordinate: s32x2, layer: s32, texel: s32x4", "", .Array, .Write },
   .{ IMAGE_WRITE_ARRAY_FUNCTION_NAME,       .[.Image], "coordinate: s32x2, layer: s32, texel: u32x4", "", .Array, .Write },
   .{ IMAGE_READ_ARRAY_FUNCTION_NAME,        .[.Image], "coordinate: s32x2, layer: s32", "f32x4", .Array, .Read },
   .{ IMAGE_READ_INT_ARRAY_FUNCTION_NAME,    .[.Image], "coordinate: s32x2, layer: s32", "s32x4", .Array, .Read },
   .{ IMAGE_READ_UINT_ARRAY_FUNCTION_NAME,   .[.Image], "coordinate: s32x2, layer: s32", "u32x4", .Array, .Read },
   .{ IMAGE_QUERY_SIZE_ARRAY_FUNCTION_NAME,     .[.Image], "", "s32x3", .Array, .StorageSize },
];

//
// atomics on a texel of a storage image. they are the atomics on pointers (AtomicAdd...) with an image and a coordinate instead of the pointer,
// and they are declared twice like RESOURCE_FUNCTIONS:
//    previous := ImageAtomicAdd(images[data.image], coordinate, count);
//    previous := ImageAtomicAdd(imageIndex, coordinate, (1).(u32));
// the type of the value has to match the format of the image: s32 for R32_SINT, u32 for R32_UINT, s64 for R64_SINT, u64 for R64_UINT, f32 for R32_SFLOAT. the compiler cant check it.
// load doesnt take a value that could choose the overload, so its type is in its name.
//
// each one is declared for each of IMAGE_ATOMIC_KINDS. 1D, 2D and 3D are overloads, the type of the coordinate decides the kind of the image. the ones for 2D arrays have Array in their name:
//    previous := ImageAtomicAddArray(images[data.image], coordinate, layer, count);
//    value    := ImageAtomicLoadArrays32(images[data.image], coordinate, layer);
//
ImageAtomic :: struct {
   name:    string;
   atomic:  string;     // the atomic on pointers that does the same
   types:   [] string;  // an overload for each one
   suffix:  string;     // the type at the end of the name
}

IMAGE_ATOMIC_KINDS :: ImageKind.[._2D, ._1D, ._3D, .Array];

GetImageAtomicName :: (atomic: ImageAtomic, kind: ImageKind) -> string { return tprint("%%%", atomic.name, ifx kind == .Array then "Array" else "", atomic.suffix); }

// what the texel is chosen with. the texel of a 2D array is the coordinate and the layer
GetImageCoordinateParameters :: (kind: ImageKind) -> string {
   if kind == {
      case ._1D;     return "coordinate: s32";
      case ._3D;     return "coordinate: s32x3";
      case .Array;   return "coordinate: s32x2, layer: s32";
   }
   return "coordinate: s32x2";
}

IMAGE_ATOMICS :: ImageAtomic.[
   .{ IMAGE_ATOMIC_LOAD_FUNCTION_NAME,             ATOMIC_LOAD_FUNCTION_NAME,             .["f32"], "" },
   .{ IMAGE_ATOMIC_LOAD_FUNCTION_NAME,             ATOMIC_LOAD_FUNCTION_NAME,             .["s32"], "s32" },
   .{ IMAGE_ATOMIC_LOAD_FUNCTION_NAME,             ATOMIC_LOAD_FUNCTION_NAME,             .["u32"], "u32" },
   .{ IMAGE_ATOMIC_LOAD_FUNCTION_NAME,             ATOMIC_LOAD_FUNCTION_NAME,             .["s64"], "s64" },
   .{ IMAGE_ATOMIC_LOAD_FUNCTION_NAME,             ATOMIC_LOAD_FUNCTION_NAME,             .["u64"], "u64" },
   .{ IMAGE_ATOMIC_STORE_FUNCTION_NAME,            ATOMIC_STORE_FUNCTION_NAME,            .["s32", "u32", "s64", "u64", "f32"], "" },
   .{ IMAGE_ATOMIC_ADD_FUNCTION_NAME,              ATOMIC_ADD_FUNCTION_NAME,              .["s32", "u32", "s64", "u64", "f32"], "" },
   .{ IMAGE_ATOMIC_MIN_FUNCTION_NAME,              ATOMIC_MIN_FUNCTION_NAME,              .["s32", "u32", "s64", "u64", "f32"], "" },
   .{ IMAGE_ATOMIC_MAX_FUNCTION_NAME,              ATOMIC_MAX_FUNCTION_NAME,              .["s32", "u32", "s64", "u64", "f32"], "" },
   .{ IMAGE_ATOMIC_AND_FUNCTION_NAME,              ATOMIC_AND_FUNCTION_NAME,              .["s32", "u32", "s64", "u64"], "" },
   .{ IMAGE_ATOMIC_OR_FUNCTION_NAME,               ATOMIC_OR_FUNCTION_NAME,               .["s32", "u32", "s64", "u64"], "" },
   .{ IMAGE_ATOMIC_XOR_FUNCTION_NAME,              ATOMIC_XOR_FUNCTION_NAME,              .["s32", "u32", "s64", "u64"], "" },
   .{ IMAGE_ATOMIC_EXCHANGE_FUNCTION_NAME,         ATOMIC_EXCHANGE_FUNCTION_NAME,         .["s32", "u32", "s64", "u64", "f32"], "" },
   .{ IMAGE_ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME, ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME, .["s32", "u32", "s64", "u64"], "" },
];

// the parameter of the intrinsic that takes the resource, and the heap the resource is in
GetHeapResourceInfo :: (resource: HeapResource) -> name: string, typeName: string, heap: string {
   if resource == {
      case .Image;   return "image",   "__Image__",   IMAGE_HEAP_VARIABLE_NAME;
      case .Sampler; return "sampler", "__Sampler__", SAMPLER_HEAP_VARIABLE_NAME;
   }

   assert(false, "resource: %", resource);
   return "", "", "";
}

#run {
   #assert cast(u32) RayFlags.Opaque                    == cast(u32) SpvRayFlagsMask.OpaqueKHRMask;
   #assert cast(u32) RayFlags.NoOpaque                  == cast(u32) SpvRayFlagsMask.NoOpaqueKHRMask;
   #assert cast(u32) RayFlags.TerminateOnFirstHit       == cast(u32) SpvRayFlagsMask.TerminateOnFirstHitKHRMask;
   #assert cast(u32) RayFlags.SkipClosestHitShader      == cast(u32) SpvRayFlagsMask.SkipClosestHitShaderKHRMask;
   #assert cast(u32) RayFlags.CullBackFacingTriangles   == cast(u32) SpvRayFlagsMask.CullBackFacingTrianglesKHRMask;
   #assert cast(u32) RayFlags.CullFrontFacingTriangles  == cast(u32) SpvRayFlagsMask.CullFrontFacingTrianglesKHRMask;
   #assert cast(u32) RayFlags.CullOpaque                == cast(u32) SpvRayFlagsMask.CullOpaqueKHRMask;
   #assert cast(u32) RayFlags.CullNoOpaque              == cast(u32) SpvRayFlagsMask.CullNoOpaqueKHRMask;
   #assert cast(u32) RayFlags.SkipTriangles             == cast(u32) SpvRayFlagsMask.SkipTrianglesKHRMask;
   #assert cast(u32) RayFlags.SkipAABBs                 == cast(u32) SpvRayFlagsMask.SkipAABBsKHRMask;
}

#run {
   #assert cast(u32) RayQueryCommitted.None      == cast(u32) SpvRayQueryCommittedIntersectionType.RayQueryCommittedIntersectionNoneKHR;
   #assert cast(u32) RayQueryCommitted.Triangle  == cast(u32) SpvRayQueryCommittedIntersectionType.RayQueryCommittedIntersectionTriangleKHR;
   #assert cast(u32) RayQueryCommitted.Generated == cast(u32) SpvRayQueryCommittedIntersectionType.RayQueryCommittedIntersectionGeneratedKHR;
   #assert cast(u32) RayQueryCandidate.Triangle  == cast(u32) SpvRayQueryCandidateIntersectionType.RayQueryCandidateIntersectionTriangleKHR;
   #assert cast(u32) RayQueryCandidate.AABB      == cast(u32) SpvRayQueryCandidateIntersectionType.RayQueryCandidateIntersectionAABBKHR;
}

// built in input variables (gl_WorkGroupID, gl_LaunchIDEXT...).
// they are only declared in the entry point if the shader uses them, and using one in a stage that doesnt have it is an error.
BuiltinVariable :: struct {
   name:          string;
   typeName:      string;
   builtIn:       SpvBuiltIn;
   stages:        ShaderStages;
   storageClass:  SpvStorageClass; // Input, or Output if the shader writes it (fragdepth)
}

// a bit for each ShaderType
ShaderStages :: enum_flags u32 {
   Task;
   Mesh;
   Fragment;
   Compute;
   Rgen;
   Rchit;
   Rmiss;
   Rahit;
   Rint;
   Rcall;
}

ALL_SHADER_STAGES :: ShaderStages.Task | .Mesh | .Fragment | .Compute | .Rgen | .Rchit | .Rmiss | .Rahit | .Rint | .Rcall;
RAY_TRACING_STAGES :: ShaderStages.Rgen | .Rchit | .Rmiss | .Rahit | .Rint | .Rcall;

// the types are what spirv requires. for the indices spirv only requires a 32 bit integer, they are s32 like in glsl.
BUILTIN_VARIABLES :: BuiltinVariable.[
   .{ "workgroupid",          "u32x3",    .WorkgroupId,              .Task | .Mesh | .Compute, .Input },
   .{ "localinvocationid",    "u32x3",    .LocalInvocationId,        .Task | .Mesh | .Compute, .Input },
   .{ "globalinvocationid",   "u32x3",    .GlobalInvocationId,       .Task | .Mesh | .Compute, .Input },
   .{ "localinvocationindex", "u32",      .LocalInvocationIndex,     .Task | .Mesh | .Compute, .Input },
   .{ "numworkgroups",        "u32x3",    .NumWorkgroups,            .Task | .Mesh | .Compute, .Input },
   // the index of the draw in an indirect draw with more than one (vkCmdDrawMeshTasksIndirectEXT...), 0 in the others. the device needs shaderDrawParameters.
   // only the first stage has it: if there is a task shader the mesh shader reads garbage, the task shader has to give it in the task payload. the compiler cant check it
   .{ "drawindex",            "s32",      .DrawIndex,                .Task | .Mesh, .Input },
   .{ "launchid",             "u32x3",    .LaunchIdKHR,              RAY_TRACING_STAGES, .Input },
   .{ "launchsize",           "u32x3",    .LaunchSizeKHR,            RAY_TRACING_STAGES, .Input },
   .{ "worldrayorigin",       "f32x3",    .WorldRayOriginKHR,        .Rchit | .Rmiss | .Rahit | .Rint, .Input },
   .{ "worldraydirection",    "f32x3",    .WorldRayDirectionKHR,     .Rchit | .Rmiss | .Rahit | .Rint, .Input },
   .{ "objectrayorigin",      "f32x3",    .ObjectRayOriginKHR,       .Rchit | .Rahit | .Rint, .Input },
   .{ "objectraydirection",   "f32x3",    .ObjectRayDirectionKHR,    .Rchit | .Rahit | .Rint, .Input },
   .{ "raytmin",              "f32",      .RayTminKHR,               .Rchit | .Rmiss | .Rahit | .Rint, .Input },
   .{ "raytmax",              "f32",      .RayTmaxKHR,               .Rchit | .Rmiss | .Rahit | .Rint, .Input },
   .{ "incomingrayflags",     "RayFlags", .IncomingRayFlagsKHR,      .Rchit | .Rmiss | .Rahit | .Rint, .Input },
   .{ "hitkind",              "u32",      .HitKindKHR,               .Rchit | .Rahit, .Input },
   .{ "instancecustomindex",  "s32",      .InstanceCustomIndexKHR,   .Rchit | .Rahit | .Rint, .Input },
   .{ "instanceid",           "s32",      .InstanceId,               .Rchit | .Rahit | .Rint, .Input },
   .{ "geometryindex",        "s32",      .RayGeometryIndexKHR,      .Rchit | .Rahit | .Rint, .Input },
   .{ "primitiveid",          "s32",      .PrimitiveId,              .Rchit | .Rahit | .Rint | .Fragment, .Input }, // in a fragment shader it is what the mesh shader wrote (meshprimitives)
   .{ "objecttoworld",        "f32x3x4",  .ObjectToWorldKHR,         .Rchit | .Rahit | .Rint, .Input },
   .{ "worldtoobject",        "f32x3x4",  .WorldToObjectKHR,         .Rchit | .Rahit | .Rint, .Input },
   .{ "hittrianglevertexpositions", "[3] f32x3", .HitTriangleVertexPositionsKHR, .Rchit | .Rahit, .Input }, // object space positions of the hit triangle (SPV_KHR_ray_tracing_position_fetch). the blas has to be built with VK_BUILD_ACCELERATION_STRUCTURE_ALLOW_DATA_ACCESS_BIT_KHR
   .{ "fragcoord",            "f32x4",    .FragCoord,                .Fragment, .Input },
   .{ "frontfacing",          "bool",     .FrontFacing,              .Fragment, .Input },
   .{ "sampleid",             "s32",      .SampleId,                 .Fragment, .Input }, // SampleRateShading
   .{ "helperinvocation",     "bool",     .HelperInvocation,         .Fragment, .Input }, // also true after discard()
   .{ "subgroupsize",         "u32",      .SubgroupSize,             ALL_SHADER_STAGES, .Input },
   .{ "subgroupinvocationid", "u32",      .SubgroupLocalInvocationId, ALL_SHADER_STAGES, .Input },
   .{ "numsubgroups",         "u32",      .NumSubgroups,             .Task | .Mesh | .Compute, .Input },
   .{ "subgroupid",           "u32",      .SubgroupId,               .Task | .Mesh | .Compute, .Input },
   .{ "barycoord",              "f32x3",  .BaryCoordKHR,             .Fragment,   .Input  },
   .{ "barycoordnoperspective", "f32x3",  .BaryCoordNoPerspKHR,      .Fragment,   .Input  },
   .{ "samplemaskin",           "u32",    .SampleMask,               .Fragment,   .Input  }, // a bit for each sample (up to 32). in spirv it is an array of one u32
   .{ "fragdepth",              "f32",    .FragDepth,                .Fragment,   .Output },
   .{ "samplemask",             "u32",    .SampleMask,               .Fragment,   .Output },
];

// T is the type, C is the component type of T (f32 for f32x3), M is the vector type of the matrix T (f32x3 for mat3),
// U, S and F are T with u32, s32 and f32 components (u32x3 for f32x3), B is T with bool components (bool3 for f32x3)
ExpandSignature :: (signature: string, type: string) -> header: string, returnType: string {
   component := type;
   shape := "";
   if (find_index_from_left(type, "x") != -1) {
      component = slice(type, 0, find_index_from_left(type, "x"));
      shape = slice(type, component.count, type.count - component.count);
   }

   vector := type;
   if (begins_with(type, "mat")) vector = tprint("f32x%", slice(type, 3, 1));

   header := replace(replace(replace(signature, "T", type), "C", component), "M", vector);
   header = replace(replace(replace(header, "U", tprint("u32%", shape)), "S", tprint("s32%", shape)), "F", tprint("f32%", shape));
   header = replace(header, "B", ifx shape then tprint("bool%", slice(shape, 1, shape.count - 1)) else "bool");
   returnType := slice(header, find_index_from_right(header, "-> ") + 3, header.count);
   return header, returnType;
}

//
// the math intrinsics have the names of hlsl, the bit functions (BitCount, BitFieldExtract...) the names of spirv. each is a GLSL.std.450 instruction or a spirv instruction.
// the overloads are declared from the signatures. in a signature T is replaced by each of the types, C by the component type of T and M by the vector type of the matrix T.
// U, S and F are T with u32, s32 and f32 components, B is T with bool components.
//
MathIntrinsicSignature :: struct {
   signature:  string;
   types:      [] string;
}

MathIntrinsic :: struct {
   name:       string;
   signatures: [] MathIntrinsicSignature;

   // GLSL.std.450 instructions by the kind of the components of the result. Bad if there is none for that kind.
   floatOp:    GLSLstd450;
   signedOp:   GLSLstd450;
   unsignedOp: GLSLstd450;

   coreOp:     SpvOp;   // a spirv instruction instead (if it is not Nop)
   broadcast:  bool;    // the scalar arguments are made vectors of the result type (clamp(v, 0, 1))
}

//
// the Math module of jai has the f32 overload of these, with the same meaning. declaring it here too would make a call ambiguous in a program that imports both,
// so the overload of Math is the intrinsic: a call to it is generated as the intrinsic (see IsIntrinsicProcedure). a shader that uses them has to import Math.
//
MATH_MODULE_INTRINSICS :: string.["sin", "cos", "tan", "asin", "acos", "atan", "atan2", "sqrt", "pow", "exp", "log", "abs", "floor", "ceil", "saturate", "lerp", "isnan", "isinf"];

// the f64 overloads of Math that are the intrinsic
MATH_MODULE_F64_INTRINSICS :: string.["sqrt", "abs", "floor", "ceil", "saturate", "lerp", "isnan", "isinf", "ldexp", "frexp"];

IsMathModuleOverload :: (name: string, type: string) -> bool {
   return (type == "f32" && array_find(MATH_MODULE_INTRINSICS, name)) || (type == "f64" && array_find(MATH_MODULE_F64_INTRINSICS, name));
}

// the integer overloads are only 32 bit. with 64 bit ones too min(x, 3) is ambiguous for jai (x: s32 can be s64 too, as the literal can be s32).
FLOATS            :: string.["f32", "f32x2", "f32x3", "f32x4"];
FLOAT_VECTORS     :: string.["f32x2", "f32x3", "f32x4"];
// for the functions that also take f64. spirv only has sin, exp, pow... and the derivatives for f32
FLOATS_AND_F64    :: string.["f32", "f32x2", "f32x3", "f32x4", "f64", "f64x2", "f64x3", "f64x4"];
ALL_FLOAT_VECTORS :: string.["f32x2", "f32x3", "f32x4", "f64x2", "f64x3", "f64x4"];
SIGNED_INTEGERS   :: string.["s32", "s32x2", "s32x3", "s32x4"];
INTEGER_VECTORS   :: string.["s32x2", "s32x3", "s32x4", "u32x2", "u32x3", "u32x4"];
INTEGERS          :: string.["s32", "s32x2", "s32x3", "s32x4", "u32", "u32x2", "u32x3", "u32x4"];
UNSIGNED_INTEGERS :: string.["u32", "u32x2", "u32x3", "u32x4"];
MATRICES          :: string.["mat2", "mat3", "mat4"];
ALL_MATRICES      :: string.["mat2", "mat3", "mat4", "f32x3x4"];

UNARY_FLOAT    :: MathIntrinsicSignature.[.{ "(x: T) -> T", FLOATS }];
UNARY_FLOAT_OR_F64 :: MathIntrinsicSignature.[.{ "(x: T) -> T", FLOATS_AND_F64 }];
BINARY_FLOAT   :: MathIntrinsicSignature.[.{ "(x: T, y: T) -> T", FLOATS }];

MATH_INTRINSICS :: MathIntrinsic.[
   .{ "sin",         UNARY_FLOAT, .Sin,         .Bad,    .Bad,    .Nop, false },
   .{ "cos",         UNARY_FLOAT, .Cos,         .Bad,    .Bad,    .Nop, false },
   .{ "tan",         UNARY_FLOAT, .Tan,         .Bad,    .Bad,    .Nop, false },
   .{ "asin",        UNARY_FLOAT, .Asin,        .Bad,    .Bad,    .Nop, false },
   .{ "acos",        UNARY_FLOAT, .Acos,        .Bad,    .Bad,    .Nop, false },
   .{ "atan",        UNARY_FLOAT, .Atan,        .Bad,    .Bad,    .Nop, false },
   .{ "atan2",       .[.{ "(y: T, x: T) -> T", FLOATS }], .Atan2, .Bad, .Bad, .Nop, false },
   .{ "sqrt",        UNARY_FLOAT_OR_F64, .Sqrt,        .Bad,    .Bad,    .Nop, false },
   .{ "inversesqrt", UNARY_FLOAT_OR_F64, .InverseSqrt, .Bad,    .Bad,    .Nop, false },
   .{ "pow",         BINARY_FLOAT, .Pow,        .Bad,    .Bad,    .Nop, false },
   .{ "sinh",        UNARY_FLOAT, .Sinh,        .Bad,    .Bad,    .Nop, false },
   .{ "cosh",        UNARY_FLOAT, .Cosh,        .Bad,    .Bad,    .Nop, false },
   .{ "tanh",        UNARY_FLOAT, .Tanh,        .Bad,    .Bad,    .Nop, false },
   .{ "asinh",       UNARY_FLOAT, .Asinh,       .Bad,    .Bad,    .Nop, false },
   .{ "acosh",       UNARY_FLOAT, .Acosh,       .Bad,    .Bad,    .Nop, false },
   .{ "atanh",       UNARY_FLOAT, .Atanh,       .Bad,    .Bad,    .Nop, false },
   .{ "exp",         UNARY_FLOAT, .Exp,         .Bad,    .Bad,    .Nop, false },
   .{ "exp2",        UNARY_FLOAT, .Exp2,        .Bad,    .Bad,    .Nop, false },
   .{ "log",         UNARY_FLOAT, .Log,         .Bad,    .Bad,    .Nop, false },
   .{ "log2",        UNARY_FLOAT, .Log2,        .Bad,    .Bad,    .Nop, false },
   .{ "ldexp",       .[.{ "(x: T, exponent: S) -> T", FLOATS_AND_F64 }], .Ldexp, .Bad, .Bad, .Nop, false }, // x * exp2(exponent)
   // these return two values. the value of the call in an expression is the first one
   .{ "modf",        .[.{ "(x: T) -> (fraction: T, whole: T)", FLOATS_AND_F64 }],    .ModfStruct,  .Bad, .Bad, .Nop, false }, // both have the sign of x. frac(x) is never negative
   .{ "frexp",       .[.{ "(x: T) -> (mantissa: T, exponent: S)", FLOATS_AND_F64 }], .FrexpStruct, .Bad, .Bad, .Nop, false }, // x is ldexp(mantissa, exponent). the mantissa is 0 or in [0.5, 1), with the sign of x
   .{ "abs",         .[.{ "(x: T) -> T", FLOATS_AND_F64 }, .{ "(x: T) -> T", SIGNED_INTEGERS }], .FAbs,  .SAbs,  .Bad, .Nop, false },
   .{ "sign",        .[.{ "(x: T) -> T", FLOATS_AND_F64 }, .{ "(x: T) -> T", SIGNED_INTEGERS }], .FSign, .SSign, .Bad, .Nop, false },
   .{ "floor",       UNARY_FLOAT_OR_F64, .Floor,       .Bad,    .Bad,    .Nop, false },
   .{ "ceil",        UNARY_FLOAT_OR_F64, .Ceil,        .Bad,    .Bad,    .Nop, false },
   .{ "round",       UNARY_FLOAT_OR_F64, .RoundEven,   .Bad,    .Bad,    .Nop, false }, // hlsl rounds halfway cases to even
   .{ "trunc",       UNARY_FLOAT_OR_F64, .Trunc,       .Bad,    .Bad,    .Nop, false },
   .{ "frac",        UNARY_FLOAT_OR_F64, .Fract,       .Bad,    .Bad,    .Nop, false },
   .{ "mod",         .[.{ "(x: T, y: T) -> T", FLOATS_AND_F64 }, .{ "(x: T, y: C) -> T", ALL_FLOAT_VECTORS }], .Bad, .Bad, .Bad, .FMod, true }, // x - y * floor(x / y), the sign of y: mod(-0.25, 1) is 0.75
   // if an argument is nan, min and max return the other one, and clamp and saturate of nan are the minimum (NMin...). with FMin... the driver would decide.
   // on the cpu they are plain comparisons, what they return for nan depends on the backend of jai
   .{ "min",         .[.{ "(x: T, y: T) -> T", FLOATS_AND_F64 }, .{ "(x: T, y: T) -> T", INTEGERS }], .NMin, .SMin, .UMin, .Nop, false },
   .{ "max",         .[.{ "(x: T, y: T) -> T", FLOATS_AND_F64 }, .{ "(x: T, y: T) -> T", INTEGERS }], .NMax, .SMax, .UMax, .Nop, false },
   .{ "clamp",       .[.{ "(x: T, minValue: T, maxValue: T) -> T", FLOATS_AND_F64 }, .{ "(x: T, minValue: T, maxValue: T) -> T", INTEGERS },
                       .{ "(x: T, minValue: C, maxValue: C) -> T", ALL_FLOAT_VECTORS }, .{ "(x: T, minValue: C, maxValue: C) -> T", INTEGER_VECTORS }], .NClamp, .SClamp, .UClamp, .Nop, true },
   .{ "saturate",    UNARY_FLOAT_OR_F64, .NClamp,      .Bad,    .Bad,    .Nop, true }, // clamp(x, 0, 1)
   .{ "lerp",        .[.{ "(a: T, b: T, t: T) -> T", FLOATS_AND_F64 }, .{ "(a: T, b: T, t: C) -> T", ALL_FLOAT_VECTORS }], .FMix, .Bad, .Bad, .Nop, true },
   .{ "step",        .[.{ "(edge: T, x: T) -> T", FLOATS_AND_F64 }, .{ "(edge: C, x: T) -> T", ALL_FLOAT_VECTORS }], .Step, .Bad, .Bad, .Nop, true },
   .{ "smoothstep",  .[.{ "(edge0: T, edge1: T, x: T) -> T", FLOATS_AND_F64 }, .{ "(edge0: C, edge1: C, x: T) -> T", ALL_FLOAT_VECTORS }], .SmoothStep, .Bad, .Bad, .Nop, true },
   .{ "dot",         .[.{ "(a: T, b: T) -> C", ALL_FLOAT_VECTORS }, .{ "(a: T, b: T) -> C", INTEGER_VECTORS }], .Bad, .Bad, .Bad, .Dot, false }, // of integers it is OpSDot or OpUDot, the device needs shaderIntegerDotProduct
   .{ "cross",       .[.{ "(a: T, b: T) -> T", .["f32x3", "f64x3"] }],    .Cross,     .Bad, .Bad, .Nop, false },
   .{ "length",      .[.{ "(x: T) -> C", ALL_FLOAT_VECTORS }],       .Length,    .Bad, .Bad, .Nop, false },
   .{ "distance",    .[.{ "(a: T, b: T) -> C", ALL_FLOAT_VECTORS }], .Distance,  .Bad, .Bad, .Nop, false },
   .{ "normalize",   .[.{ "(x: T) -> T", ALL_FLOAT_VECTORS }],       .Normalize, .Bad, .Bad, .Nop, false },
   .{ "reflect",     .[.{ "(incident: T, normal: T) -> T", ALL_FLOAT_VECTORS }], .Reflect, .Bad, .Bad, .Nop, false },
   .{ "refract",     .[.{ "(incident: T, normal: T, eta: C) -> T", ALL_FLOAT_VECTORS }], .Refract, .Bad, .Bad, .Nop, false },
   .{ "transpose",   .[.{ "(m: T) -> T", MATRICES }],            .Bad,           .Bad, .Bad, .Transpose, false },
   .{ "determinant", .[.{ "(m: T) -> f32", MATRICES }],          .Determinant,   .Bad, .Bad, .Nop, false },
   .{ "inverse",     .[.{ "(m: T) -> T", MATRICES }],            .MatrixInverse, .Bad, .Bad, .Nop, false },
   // matrix times matrix, matrix times column vector, row vector times matrix, matrix times scalar (jai doesnt allow an operator for it)
   .{ "mul",         .[.{ "(a: T, b: T) -> T", MATRICES }, .{ "(m: T, v: M) -> M", MATRICES }, .{ "(v: M, m: T) -> M", MATRICES }, .{ "(m: T, s: f32) -> T", ALL_MATRICES }], .Bad, .Bad, .Bad, .MatrixTimesMatrix, false },
   // column vector times row vector. the column i of the result is a * b[i]
   .{ "outerproduct", .[.{ "(a: M, b: M) -> T", MATRICES }], .Bad, .Bad, .Bad, .OuterProduct, false },
   // derivatives, fragment shaders only
   .{ "ddx",         UNARY_FLOAT, .Bad,         .Bad,    .Bad,    .DPdx,   false },
   .{ "ddy",         UNARY_FLOAT, .Bad,         .Bad,    .Bad,    .DPdy,   false },
   .{ "fwidth",      UNARY_FLOAT, .Bad,         .Bad,    .Bad,    .Fwidth, false },
   // fine: each row (ddx) or column (ddy) of the 2x2 pixels has its own derivative. coarse: the 4 pixels have the same one. the driver chooses one of the two for the ones above
   .{ "ddxfine",      UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .DPdxFine,     false },
   .{ "ddyfine",      UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .DPdyFine,     false },
   .{ "fwidthfine",   UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .FwidthFine,   false },
   .{ "ddxcoarse",    UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .DPdxCoarse,   false },
   .{ "ddycoarse",    UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .DPdyCoarse,   false },
   .{ "fwidthcoarse", UNARY_FLOAT, .Bad,        .Bad,    .Bad,    .FwidthCoarse, false },

   // a float is nan or infinity. of a vector it is a bool for each component: if any(isnan(v))
   .{ "isnan",       .[.{ "(x: T) -> B", FLOATS_AND_F64 }], .Bad, .Bad, .Bad, .IsNan, false },
   .{ "isinf",       .[.{ "(x: T) -> B", FLOATS_AND_F64 }], .Bad, .Bad, .Bad, .IsInf, false },

   // true if any component is true, if all of them are
   .{ "any",         .[.{ "(x: T) -> bool", .["bool2", "bool3", "bool4"] }], .Bad, .Bad, .Bad, ._Any, false },
   .{ "all",         .[.{ "(x: T) -> bool", .["bool2", "bool3", "bool4"] }], .Bad, .Bad, .Bad, .All,  false },

   // bitcasts: the same bits as another type
   .{ "asuint",       .[.{ "(x: T) -> U", FLOATS }, .{ "(x: T) -> U", SIGNED_INTEGERS }],            .Bad, .Bad, .Bad, .Bitcast, false },
   .{ "asint",        .[.{ "(x: T) -> S", FLOATS }, .{ "(x: T) -> S", UNSIGNED_INTEGERS }],          .Bad, .Bad, .Bad, .Bitcast, false },
   .{ "asfloat",      .[.{ "(x: T) -> F", SIGNED_INTEGERS }, .{ "(x: T) -> F", UNSIGNED_INTEGERS }], .Bad, .Bad, .Bad, .Bitcast, false },

   // the bits of an integer. FindMSB and FindLSB are -1 if no bit is set
   .{ "BitCount",   .[.{ "(x: T) -> T", INTEGERS }], .Bad, .Bad,      .Bad,      .BitCount,   false },
   .{ "BitReverse", .[.{ "(x: T) -> T", INTEGERS }], .Bad, .Bad,      .Bad,      .BitReverse, false },
   .{ "FindMSB",    .[.{ "(x: T) -> T", INTEGERS }], .Bad, .FindSMsb, .FindUMsb, .Nop,        false },
   .{ "FindLSB",    .[.{ "(x: T) -> T", INTEGERS }], .Bad, .FindILsb, .FindILsb, .Nop,        false },

   // the bits [offset, offset + count) of an integer. offset + count can not be more than 32.
   // BitFieldExtract(x, 8, 4) is (x >> 8) & 0xF, but of a signed integer the highest bit of the field is the sign (it is OpBitFieldUExtract for u32).
   // BitFieldInsert(x, value, 8, 4) is x with these bits replaced by the low 4 bits of value.
   .{ "BitFieldExtract", .[.{ "(x: T, offset: s32, count: s32) -> T", INTEGERS }],           .Bad, .Bad, .Bad, .BitFieldSExtract, false },
   .{ "BitFieldInsert",  .[.{ "(x: T, value: T, offset: s32, count: s32) -> T", INTEGERS }], .Bad, .Bad, .Bad, .BitFieldInsert,   false },

   // packing: two or four small floats in a u32 (half floats, or normalized to 8 or 16 bits)
   .{ "packhalf2x16",    .[.{ "(v: f32x2) -> u32", .["f32x2"] }], .Bad,             .Bad, .PackHalf2x16,  .Nop, false },
   .{ "unpackhalf2x16",  .[.{ "(x: u32) -> f32x2", .["u32"] }],   .UnpackHalf2x16,  .Bad, .Bad,           .Nop, false },
   .{ "packunorm4x8",    .[.{ "(v: f32x4) -> u32", .["f32x4"] }], .Bad,             .Bad, .PackUnorm4x8,  .Nop, false },
   .{ "unpackunorm4x8",  .[.{ "(x: u32) -> f32x4", .["u32"] }],   .UnpackUnorm4x8,  .Bad, .Bad,           .Nop, false },
   .{ "packsnorm4x8",    .[.{ "(v: f32x4) -> u32", .["f32x4"] }], .Bad,             .Bad, .PackSnorm4x8,  .Nop, false },
   .{ "unpacksnorm4x8",  .[.{ "(x: u32) -> f32x4", .["u32"] }],   .UnpackSnorm4x8,  .Bad, .Bad,           .Nop, false },
   .{ "packunorm2x16",   .[.{ "(v: f32x2) -> u32", .["f32x2"] }], .Bad,             .Bad, .PackUnorm2x16, .Nop, false },
   .{ "unpackunorm2x16", .[.{ "(x: u32) -> f32x2", .["u32"] }],   .UnpackUnorm2x16, .Bad, .Bad,           .Nop, false },
   .{ "packsnorm2x16",   .[.{ "(v: f32x2) -> u32", .["f32x2"] }], .Bad,             .Bad, .PackSnorm2x16, .Nop, false },
   .{ "unpacksnorm2x16", .[.{ "(x: u32) -> f32x2", .["u32"] }],   .UnpackSnorm2x16, .Bad, .Bad,           .Nop, false },
];

//
// the subgroup operations (OpGroupNonUniform*). the overloads are declared from the signatures like the math intrinsics.
// the instruction is op, or if op is Nop the one for the kind of the components of the first argument (Nop if there is none for that kind).
// the arithmetic ones and the ballot bit counts take a group operation (Reduce, InclusiveScan, ExclusiveScan) after the scope.
//
SubgroupIntrinsic :: struct {
   name:          string;
   signatures:    [] MathIntrinsicSignature;
   capability:    SpvCapability;

   op:            SpvOp;
   floatOp:       SpvOp;
   signedOp:      SpvOp;
   unsignedOp:    SpvOp;
   boolOp:        SpvOp;

   operation:     SpvGroupOperation; // NO_GROUP_OPERATION if the instruction doesnt take one
}

NO_GROUP_OPERATION :: SpvGroupOperation.Max;

SUBGROUP_NUMBERS :: string.["f32", "f32x2", "f32x3", "f32x4", "s32", "s32x2", "s32x3", "s32x4", "u32", "u32x2", "u32x3", "u32x4"];
SUBGROUP_BITS    :: string.["s32", "s32x2", "s32x3", "s32x4", "u32", "u32x2", "u32x3", "u32x4", "bool"];
SUBGROUP_VALUES  :: string.["f32", "f32x2", "f32x3", "f32x4", "s32", "s32x2", "s32x3", "s32x4", "u32", "u32x2", "u32x3", "u32x4", "bool"];

SUBGROUP_REDUCE    :: MathIntrinsicSignature.[.{ "(value: T) -> T", SUBGROUP_NUMBERS }];
SUBGROUP_BITWISE   :: MathIntrinsicSignature.[.{ "(value: T) -> T", SUBGROUP_BITS }];
SUBGROUP_BALLOT_U32 :: MathIntrinsicSignature.[.{ "(mask: u32x4) -> u32", .["u32x4"] }];

SUBGROUP_INTRINSICS :: SubgroupIntrinsic.[
   .{ "SubgroupElect",          .[.{ "() -> bool", .["bool"] }],                    .GroupNonUniform,     .GroupNonUniformElect, .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },

   // vote
   .{ "SubgroupAll",            .[.{ "(value: bool) -> bool", .["bool"] }],         .GroupNonUniformVote, .GroupNonUniformAll,      .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupAny",            .[.{ "(value: bool) -> bool", .["bool"] }],         .GroupNonUniformVote, .GroupNonUniformAny,      .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupAllEqual",       .[.{ "(value: T) -> bool", SUBGROUP_VALUES }],      .GroupNonUniformVote, .GroupNonUniformAllEqual, .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },

   // ballot. a ballot has a bit for each invocation of the subgroup (the ones whose value is true)
   .{ "SubgroupBroadcast",               .[.{ "(value: T, id: u32) -> T", SUBGROUP_VALUES }],              .GroupNonUniformBallot, .GroupNonUniformBroadcast,        .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupBroadcastFirst",          .[.{ "(value: T) -> T", SUBGROUP_VALUES }],                       .GroupNonUniformBallot, .GroupNonUniformBroadcastFirst,   .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupBallot",                  .[.{ "(value: bool) -> u32x4", .["bool"] }],                      .GroupNonUniformBallot, .GroupNonUniformBallot,           .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupInverseBallot",           .[.{ "(mask: u32x4) -> bool", .["u32x4"] }],                      .GroupNonUniformBallot, .GroupNonUniformInverseBallot,    .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupBallotBitExtract",        .[.{ "(mask: u32x4, index: u32) -> bool", .["u32x4"] }],          .GroupNonUniformBallot, .GroupNonUniformBallotBitExtract, .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupBallotBitCount",          SUBGROUP_BALLOT_U32, .GroupNonUniformBallot, .GroupNonUniformBallotBitCount, .Nop, .Nop, .Nop, .Nop, .Reduce },
   .{ "SubgroupBallotInclusiveBitCount", SUBGROUP_BALLOT_U32, .GroupNonUniformBallot, .GroupNonUniformBallotBitCount, .Nop, .Nop, .Nop, .Nop, .InclusiveScan },
   .{ "SubgroupBallotExclusiveBitCount", SUBGROUP_BALLOT_U32, .GroupNonUniformBallot, .GroupNonUniformBallotBitCount, .Nop, .Nop, .Nop, .Nop, .ExclusiveScan },
   .{ "SubgroupBallotFindLSB",           SUBGROUP_BALLOT_U32, .GroupNonUniformBallot, .GroupNonUniformBallotFindLSB,  .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupBallotFindMSB",           SUBGROUP_BALLOT_U32, .GroupNonUniformBallot, .GroupNonUniformBallotFindMSB,  .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },

   // arithmetic. the reduction of the values of the subgroup, the inclusive scan (the invocations up to this one) and the exclusive scan (the ones before this one)
   .{ "SubgroupAdd",          SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFAdd, .GroupNonUniformIAdd,       .GroupNonUniformIAdd,       .Nop,                       .Reduce },
   .{ "SubgroupMul",          SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMul, .GroupNonUniformIMul,       .GroupNonUniformIMul,       .Nop,                       .Reduce },
   .{ "SubgroupMin",          SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMin, .GroupNonUniformSMin,       .GroupNonUniformUMin,       .Nop,                       .Reduce },
   .{ "SubgroupMax",          SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMax, .GroupNonUniformSMax,       .GroupNonUniformUMax,       .Nop,                       .Reduce },
   .{ "SubgroupAnd",          SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseAnd, .GroupNonUniformBitwiseAnd, .GroupNonUniformLogicalAnd, .Reduce },
   .{ "SubgroupOr",           SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseOr,  .GroupNonUniformBitwiseOr,  .GroupNonUniformLogicalOr,  .Reduce },
   .{ "SubgroupXor",          SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseXor, .GroupNonUniformBitwiseXor, .GroupNonUniformLogicalXor, .Reduce },
   .{ "SubgroupInclusiveAdd", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFAdd, .GroupNonUniformIAdd,       .GroupNonUniformIAdd,       .Nop,                       .InclusiveScan },
   .{ "SubgroupInclusiveMul", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMul, .GroupNonUniformIMul,       .GroupNonUniformIMul,       .Nop,                       .InclusiveScan },
   .{ "SubgroupInclusiveMin", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMin, .GroupNonUniformSMin,       .GroupNonUniformUMin,       .Nop,                       .InclusiveScan },
   .{ "SubgroupInclusiveMax", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMax, .GroupNonUniformSMax,       .GroupNonUniformUMax,       .Nop,                       .InclusiveScan },
   .{ "SubgroupInclusiveAnd", SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseAnd, .GroupNonUniformBitwiseAnd, .GroupNonUniformLogicalAnd, .InclusiveScan },
   .{ "SubgroupInclusiveOr",  SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseOr,  .GroupNonUniformBitwiseOr,  .GroupNonUniformLogicalOr,  .InclusiveScan },
   .{ "SubgroupInclusiveXor", SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseXor, .GroupNonUniformBitwiseXor, .GroupNonUniformLogicalXor, .InclusiveScan },
   .{ "SubgroupExclusiveAdd", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFAdd, .GroupNonUniformIAdd,       .GroupNonUniformIAdd,       .Nop,                       .ExclusiveScan },
   .{ "SubgroupExclusiveMul", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMul, .GroupNonUniformIMul,       .GroupNonUniformIMul,       .Nop,                       .ExclusiveScan },
   .{ "SubgroupExclusiveMin", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMin, .GroupNonUniformSMin,       .GroupNonUniformUMin,       .Nop,                       .ExclusiveScan },
   .{ "SubgroupExclusiveMax", SUBGROUP_REDUCE,  .GroupNonUniformArithmetic, .Nop, .GroupNonUniformFMax, .GroupNonUniformSMax,       .GroupNonUniformUMax,       .Nop,                       .ExclusiveScan },
   .{ "SubgroupExclusiveAnd", SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseAnd, .GroupNonUniformBitwiseAnd, .GroupNonUniformLogicalAnd, .ExclusiveScan },
   .{ "SubgroupExclusiveOr",  SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseOr,  .GroupNonUniformBitwiseOr,  .GroupNonUniformLogicalOr,  .ExclusiveScan },
   .{ "SubgroupExclusiveXor", SUBGROUP_BITWISE, .GroupNonUniformArithmetic, .Nop, .Nop,                 .GroupNonUniformBitwiseXor, .GroupNonUniformBitwiseXor, .GroupNonUniformLogicalXor, .ExclusiveScan },

   // shuffle: the value of another invocation. ShuffleXor: the invocation is this one xor mask. ShuffleUp/Down: this one minus/plus delta
   .{ "SubgroupShuffle",      .[.{ "(value: T, id: u32) -> T", SUBGROUP_VALUES }],    .GroupNonUniformShuffle,         .GroupNonUniformShuffle,     .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupShuffleXor",   .[.{ "(value: T, mask: u32) -> T", SUBGROUP_VALUES }],  .GroupNonUniformShuffle,         .GroupNonUniformShuffleXor,  .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupShuffleUp",    .[.{ "(value: T, delta: u32) -> T", SUBGROUP_VALUES }], .GroupNonUniformShuffleRelative, .GroupNonUniformShuffleUp,   .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupShuffleDown",  .[.{ "(value: T, delta: u32) -> T", SUBGROUP_VALUES }], .GroupNonUniformShuffleRelative, .GroupNonUniformShuffleDown, .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },

   // quad: 4 invocations of the subgroup whose ids are next to each other, in a fragment shader they are 2x2 pixels (0 1 is the upper row, 2 3 the lower one). index is 0 to 3.
   // the swaps give the value of the neighbour in the quad. Any and All need the feature shaderQuadControl (VK_KHR_shader_quad_control)
   .{ "SubgroupQuadBroadcast",      .[.{ "(value: T, index: u32) -> T", SUBGROUP_VALUES }], .GroupNonUniformQuad, .GroupNonUniformQuadBroadcast, .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupQuadSwapHorizontal", .[.{ "(value: T) -> T", SUBGROUP_VALUES }],             .GroupNonUniformQuad, .GroupNonUniformQuadSwap,      .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupQuadSwapVertical",   .[.{ "(value: T) -> T", SUBGROUP_VALUES }],             .GroupNonUniformQuad, .GroupNonUniformQuadSwap,      .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupQuadSwapDiagonal",   .[.{ "(value: T) -> T", SUBGROUP_VALUES }],             .GroupNonUniformQuad, .GroupNonUniformQuadSwap,      .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupQuadAny",            .[.{ "(value: bool) -> bool", .["bool"] }],             .QuadControlKHR,      .GroupNonUniformQuadAnyKHR,    .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
   .{ "SubgroupQuadAll",            .[.{ "(value: bool) -> bool", .["bool"] }],             .QuadControlKHR,      .GroupNonUniformQuadAllKHR,    .Nop, .Nop, .Nop, .Nop, NO_GROUP_OPERATION },
];

//
// the functions of a ray query. a ray query traces from any shader, RayQueryInitialize starts it. the first parameter is the address of the query.
// the ones about an intersection are about the committed one (the closest hit that was confirmed) or the candidate one (the hit Proceed stopped at)
//
RayQueryIntersection :: enum u8 {
   None;       // the instruction is not about an intersection
   Committed;
   Candidate;
   Argument;   // the committed parameter says which one (it must be a constant)
}

RayQueryIntrinsic :: struct {
   name:          string;
   signature:     string;
   op:            SpvOp;
   intersection:  RayQueryIntersection;
}

RAY_QUERY_INTRINSICS :: RayQueryIntrinsic.[
   .{ "RayQueryInitialize",                         "(q: *RayQuery, tlas: u64, rayFlags: RayFlags, cullMask: u32, origin: f32x3, tMin: f32, direction: f32x3, tMax: f32)", .RayQueryInitializeKHR, .None },
   .{ "RayQueryProceed",                            "(q: *RayQuery) -> bool",                      .RayQueryProceedKHR,                               .None      },
   .{ "RayQueryTerminate",                          "(q: *RayQuery)",                              .RayQueryTerminateKHR,                             .None      },
   .{ "RayQueryConfirmIntersection",                "(q: *RayQuery)",                              .RayQueryConfirmIntersectionKHR,                   .None      },
   .{ "RayQueryGenerateIntersection",               "(q: *RayQuery, t: f32)",                      .RayQueryGenerateIntersectionKHR,                  .None      },
   .{ "RayQueryGetCommittedType",                   "(q: *RayQuery) -> RayQueryCommitted",         .RayQueryGetIntersectionTypeKHR,                   .Committed },
   .{ "RayQueryGetCandidateType",                   "(q: *RayQuery) -> RayQueryCandidate",         .RayQueryGetIntersectionTypeKHR,                   .Candidate },
   .{ "RayQueryGetIntersectionT",                   "(q: *RayQuery, committed: bool) -> f32",      .RayQueryGetIntersectionTKHR,                      .Argument  },
   .{ "RayQueryGetIntersectionBarycentrics",        "(q: *RayQuery, committed: bool) -> f32x2",    .RayQueryGetIntersectionBarycentricsKHR,           .Argument  },
   .{ "RayQueryGetIntersectionInstanceCustomIndex", "(q: *RayQuery, committed: bool) -> s32",      .RayQueryGetIntersectionInstanceCustomIndexKHR,    .Argument  },
   .{ "RayQueryGetIntersectionInstanceId",          "(q: *RayQuery, committed: bool) -> s32",      .RayQueryGetIntersectionInstanceIdKHR,             .Argument  },
   .{ "RayQueryGetIntersectionGeometryIndex",       "(q: *RayQuery, committed: bool) -> s32",      .RayQueryGetIntersectionGeometryIndexKHR,          .Argument  },
   .{ "RayQueryGetIntersectionPrimitiveIndex",      "(q: *RayQuery, committed: bool) -> s32",      .RayQueryGetIntersectionPrimitiveIndexKHR,         .Argument  },
   .{ "RayQueryGetIntersectionFrontFace",           "(q: *RayQuery, committed: bool) -> bool",     .RayQueryGetIntersectionFrontFaceKHR,              .Argument  },
   .{ "RayQueryGetIntersectionObjectRayOrigin",     "(q: *RayQuery, committed: bool) -> f32x3",    .RayQueryGetIntersectionObjectRayOriginKHR,        .Argument  },
   .{ "RayQueryGetIntersectionObjectRayDirection",  "(q: *RayQuery, committed: bool) -> f32x3",    .RayQueryGetIntersectionObjectRayDirectionKHR,     .Argument  },
   .{ "RayQueryGetIntersectionObjectToWorld",       "(q: *RayQuery, committed: bool) -> f32x3x4",  .RayQueryGetIntersectionObjectToWorldKHR,          .Argument  },
   .{ "RayQueryGetIntersectionWorldToObject",       "(q: *RayQuery, committed: bool) -> f32x3x4",  .RayQueryGetIntersectionWorldToObjectKHR,          .Argument  },
   .{ "RayQueryGetIntersectionTriangleVertexPositions", "(q: *RayQuery, committed: bool) -> [3] f32x3", .RayQueryGetIntersectionTriangleVertexPositionsKHR, .Argument }, // object space, see hittrianglevertexpositions
   .{ "RayQueryGetIntersectionInstanceShaderBindingTableRecordOffset", "(q: *RayQuery, committed: bool) -> u32", .RayQueryGetIntersectionInstanceShaderBindingTableRecordOffsetKHR, .Argument },
   .{ "RayQueryGetIntersectionCandidateAABBOpaque", "(q: *RayQuery) -> bool",                      .RayQueryGetIntersectionCandidateAABBOpaqueKHR,    .None      }, // only if the candidate is an AABB
   .{ "RayQueryGetRayTMin",                         "(q: *RayQuery) -> f32",                       .RayQueryGetRayTMinKHR,                            .None      },
   .{ "RayQueryGetRayFlags",                        "(q: *RayQuery) -> RayFlags",                  .RayQueryGetRayFlagsKHR,                           .None      },
   .{ "RayQueryGetWorldRayOrigin",                  "(q: *RayQuery) -> f32x3",                     .RayQueryGetWorldRayOriginKHR,                     .None      },
   .{ "RayQueryGetWorldRayDirection",               "(q: *RayQuery) -> f32x3",                     .RayQueryGetWorldRayDirectionKHR,                  .None      },
];

//
// the functions of a hit object (SPV_EXT_shader_invocation_reorder).
// a hit object is what a trace found (a hit, a miss or nothing), without running the hit or miss shader. the shader can be run later, after the invocations are reordered by ReorderThread.
// the first parameter is the address of the hit object (ReorderThread with a hint doesnt take one). the overloads are the optional operands: the hint and its bits, the hit kind.
// payload is the address of a @payload variable, attributes is the address of a @hitobjectattribute variable.
//
HitObjectIntrinsic :: struct {
   name:       string;
   signature:  string;
   op:         SpvOp;
}

HIT_OBJECT_INTRINSICS :: HitObjectIntrinsic.[
   // a trace that records what it found in the hit object, the hit or miss shader is not run
   .{ "HitObjectTraceRay",                         "(h: *HitObject, tlas: u64, rayFlags: RayFlags, cullMask: u32, sbtOffset: u32, sbtStride: u32, missIndex: u32, rayOrigin: f32x3, rayTMin: f32, rayDirection: f32x3, rayTMax: f32, payload: *$T)", .HitObjectTraceRayEXT },

   // HitObjectTraceRay, then ReorderThread and HitObjectExecuteShader in one. only in rgen shaders
   .{ "HitObjectTraceReorderExecute",              "(h: *HitObject, tlas: u64, rayFlags: RayFlags, cullMask: u32, sbtOffset: u32, sbtStride: u32, missIndex: u32, rayOrigin: f32x3, rayTMin: f32, rayDirection: f32x3, rayTMax: f32, payload: *$T)", .HitObjectTraceReorderExecuteEXT },
   .{ "HitObjectTraceReorderExecute",              "(h: *HitObject, tlas: u64, rayFlags: RayFlags, cullMask: u32, sbtOffset: u32, sbtStride: u32, missIndex: u32, rayOrigin: f32x3, rayTMin: f32, rayDirection: f32x3, rayTMax: f32, payload: *$T, hint: u32, bits: u32)", .HitObjectTraceReorderExecuteEXT },

   .{ "HitObjectRecordFromQuery",                  "(h: *HitObject, q: *RayQuery, sbtRecordIndex: u32, attributes: *$T)",                                                    .HitObjectRecordFromQueryEXT                     },
   .{ "HitObjectRecordFromQuery",                  "(h: *HitObject, q: *RayQuery, sbtRecordIndex: u32, attributes: *$T, hitKind: u32)",                                      .HitObjectRecordFromQueryEXT                     },
   .{ "HitObjectRecordMiss",                       "(h: *HitObject, rayFlags: RayFlags, missIndex: u32, rayOrigin: f32x3, rayTMin: f32, rayDirection: f32x3, rayTMax: f32)", .HitObjectRecordMissEXT                         },
   .{ "HitObjectRecordEmpty",                      "(h: *HitObject)",                                                                                                        .HitObjectRecordEmptyEXT                        },
   .{ "HitObjectExecuteShader",                    "(h: *HitObject, payload: *$T)",                                                                                          .HitObjectExecuteShaderEXT                      },
   .{ "HitObjectReorderExecuteShader",             "(h: *HitObject, payload: *$T)",                                                                                          .HitObjectReorderExecuteShaderEXT               },
   .{ "HitObjectReorderExecuteShader",             "(h: *HitObject, payload: *$T, hint: u32, bits: u32)",                                                                    .HitObjectReorderExecuteShaderEXT               },
   .{ "HitObjectGetAttributes",                    "(h: *HitObject, attributes: *$T)",                                                                                       .HitObjectGetAttributesEXT                      },
   .{ "HitObjectSetShaderBindingTableRecordIndex", "(h: *HitObject, sbtRecordIndex: u32)",                                                                                   .HitObjectSetShaderBindingTableRecordIndexEXT   },
   .{ "HitObjectIsEmpty",                          "(h: *HitObject) -> bool",                                                                                                .HitObjectIsEmptyEXT                            },
   .{ "HitObjectIsHit",                            "(h: *HitObject) -> bool",                                                                                                .HitObjectIsHitEXT                              },
   .{ "HitObjectIsMiss",                           "(h: *HitObject) -> bool",                                                                                                .HitObjectIsMissEXT                             },
   .{ "HitObjectGetRayTMin",                       "(h: *HitObject) -> f32",                                                                                                 .HitObjectGetRayTMinEXT                         },
   .{ "HitObjectGetRayTMax",                       "(h: *HitObject) -> f32",                                                                                                 .HitObjectGetRayTMaxEXT                         },
   .{ "HitObjectGetRayFlags",                      "(h: *HitObject) -> RayFlags",                                                                                            .HitObjectGetRayFlagsEXT                        },
   .{ "HitObjectGetWorldRayOrigin",                "(h: *HitObject) -> f32x3",                                                                                               .HitObjectGetWorldRayOriginEXT                  },
   .{ "HitObjectGetWorldRayDirection",             "(h: *HitObject) -> f32x3",                                                                                               .HitObjectGetWorldRayDirectionEXT               },
   .{ "HitObjectGetObjectRayOrigin",               "(h: *HitObject) -> f32x3",                                                                                               .HitObjectGetObjectRayOriginEXT                 },
   .{ "HitObjectGetObjectRayDirection",            "(h: *HitObject) -> f32x3",                                                                                               .HitObjectGetObjectRayDirectionEXT              },
   .{ "HitObjectGetObjectToWorld",                 "(h: *HitObject) -> f32x3x4",                                                                                             .HitObjectGetObjectToWorldEXT                   },
   .{ "HitObjectGetWorldToObject",                 "(h: *HitObject) -> f32x3x4",                                                                                             .HitObjectGetWorldToObjectEXT                   },
   .{ "HitObjectGetIntersectionTriangleVertexPositions", "(h: *HitObject) -> [3] f32x3",                                                                                 .HitObjectGetIntersectionTriangleVertexPositionsEXT }, // object space, see hittrianglevertexpositions
   .{ "HitObjectGetInstanceCustomIndex",           "(h: *HitObject) -> s32",                                                                                                 .HitObjectGetInstanceCustomIndexEXT             },
   .{ "HitObjectGetInstanceId",                    "(h: *HitObject) -> s32",                                                                                                 .HitObjectGetInstanceIdEXT                      },
   .{ "HitObjectGetGeometryIndex",                 "(h: *HitObject) -> s32",                                                                                                 .HitObjectGetGeometryIndexEXT                   },
   .{ "HitObjectGetPrimitiveIndex",                "(h: *HitObject) -> s32",                                                                                                 .HitObjectGetPrimitiveIndexEXT                  },
   .{ "HitObjectGetHitKind",                       "(h: *HitObject) -> u32",                                                                                                 .HitObjectGetHitKindEXT                         },
   .{ "HitObjectGetShaderBindingTableRecordIndex", "(h: *HitObject) -> u32",                                                                                                 .HitObjectGetShaderBindingTableRecordIndexEXT   },
   .{ "HitObjectGetShaderRecordBufferHandle",      "(h: *HitObject) -> u32x2",                                                                                               .HitObjectGetShaderRecordBufferHandleEXT        },

   // the invocations are reordered by the hint (its lowest bits bits are used) and/or by the hit object, so the ones that run the same shader are together. only in rgen shaders
   .{ "ReorderThread",                             "(hint: u32, bits: u32)",                                                                                                 .ReorderThreadWithHintEXT                       },
   .{ "ReorderThread",                             "(h: *HitObject)",                                                                                                        .ReorderThreadWithHitObjectEXT                  },
   .{ "ReorderThread",                             "(h: *HitObject, hint: u32, bits: u32)",                                                                                  .ReorderThreadWithHitObjectEXT                  },
];


// the note of the intrinsic procedures and of the variables of this module (spirvIntrinsics and its members images, meshvertices, workgroupid..., the push data variables).
// the compiler finds the variables by their name and this note, so the variables of the program that have the same names are not taken for them (see RegisterIntrinsicVariable).
INTRINSIC_NOTE_NAME :: "intrinsic";

// the variable whose members are the intrinsics (see SpirvIntrinsics). the compiler finds it by this name and the intrinsic note
INTRINSICS_VARIABLE_NAME :: "spirvIntrinsics";

VECTOR_CAST_NAME :: "vectorcast";

// the number of components if it is a vector type (x, y, z, w of one type, and the #overlay members), 0 if it is not
VectorComponentCount :: (type: *Type_Info) -> int {
   if (type.type != .STRUCT) return 0;
   members := (cast(*Type_Info_Struct) type).members;
   count := 0;
   while count < members.count && !(members[count].flags & .OVERLAY)  count += 1;
   if (count < 2 || count > 4) return 0;

   component := members[0].type;
   if (component.type != .INTEGER && component.type != .FLOAT && component.type != .BOOL) return 0;
   for 0..count - 1  if (members[it].name != slice("xyzw", it, 1) || members[it].type != component) return 0;
   for count..members.count - 1  if (!(members[it].flags & .OVERLAY)) return 0;
   return count;
}

// the #modify of vectorcast: both are vector types of integers or floats with the same number of components
VectorCastIsAllowed :: (to: Type, from: Type) -> bool, string {
   ComponentCount :: (type: *Type_Info) -> int {
      count := VectorComponentCount(type);
      if (count > 0 && (cast(*Type_Info_Struct) type).members[0].type.type == .BOOL) return 0;
      return count;
   }

   toCount := ComponentCount(cast(*Type_Info) to);
   fromCount := ComponentCount(cast(*Type_Info) from);
   if (toCount == 0)        return false, tprint("% converts to a vector type of integers or floats (f32x3, s32x2...), not to %. use cast for a scalar", VECTOR_CAST_NAME, to);
   if (fromCount == 0)      return false, tprint("% converts a vector of integers or floats (f32x3, s32x2...), not %. use cast for a scalar", VECTOR_CAST_NAME, from);
   if (toCount != fromCount) return false, tprint("% converts each component, % and % dont have the same number of components", VECTOR_CAST_NAME, to, from);
   return true, "";
}

SWIZZLE_NAME :: "swizzle";

// the index of a component of a vector, -1 if there is no such component. rgba are other names of xyzw
VectorComponentIndex :: (name: u8) -> int {
   if name == {
      case #char "x"; #through;
      case #char "r"; return 0;
      case #char "y"; #through;
      case #char "g"; return 1;
      case #char "z"; #through;
      case #char "b"; return 2;
      case #char "w"; #through;
      case #char "a"; return 3;
   }
   return -1;
}

// the #modify of swizzle. the type is the vector type of the components: f32x2 for the "xz" of a f32x4
SwizzleIsAllowed :: (vector: Type, components: string, isWrite: bool) -> bool, string, Type {
   IsColorName :: (name: u8) -> bool { return name == #char "r" || name == #char "g" || name == #char "b" || name == #char "a"; }

   count := VectorComponentCount(cast(*Type_Info) vector);
   if (count == 0) return false, tprint("% takes a vector (f32x3, s32x2...), not %", SWIZZLE_NAME, vector), void;
   if (components.count < 2 || components.count > 4) return false, tprint("% takes 2 to 4 components (\"xz\", \"zyx\"...), not \"%\". one component is v.x", SWIZZLE_NAME, components), void;

   for components {
      index := VectorComponentIndex(it);
      if (index == -1 || index >= count) return false, tprint("% has no component '%' (the \"%\" of %). its components are \"%\" or \"%\"", vector, slice(components, it_index, 1), components, SWIZZLE_NAME, slice("xyzw", 0, count), slice("rgba", 0, count)), void;
      if (IsColorName(it) != IsColorName(components[0])) return false, tprint("\"%\" mixes the names xyzw and rgba, use one of them", components), void;
      if (!isWrite) continue;
      for previous: 0..it_index - 1  if (components[previous] == it) return false, tprint("\"%\" writes component '%' twice", components, slice(components, it_index, 1)), void;
   }

   Vectors :: struct { component: Type; vectors: [3] Type; }
   VECTORS :: Vectors.[
      .{ bool, .[bool2, bool3, bool4] },
      .{ u8,   .[u8x2,  u8x3,  u8x4]  }, .{ s8,  .[s8x2,  s8x3,  s8x4]  },
      .{ u16,  .[u16x2, u16x3, u16x4] }, .{ s16, .[s16x2, s16x3, s16x4] },
      .{ u32,  .[u32x2, u32x3, u32x4] }, .{ s32, .[s32x2, s32x3, s32x4] },
      .{ u64,  .[u64x2, u64x3, u64x4] }, .{ s64, .[s64x2, s64x3, s64x4] },
      .{ f32,  .[f32x2, f32x3, f32x4] }, .{ f64, .[f64x2, f64x3, f64x4] },
   ];
   component := (cast(*Type_Info_Struct) vector).members[0].type;
   for VECTORS  if (cast(*Type_Info) it.component == component) return true, "", it.vectors[components.count - 2];
   return false, tprint("% is not a vector type of this module", vector), void;
}

// the cpu implementation of swizzle
SwizzleBody :: (components: string, isWrite: bool) -> string {
   builder: String_Builder;
   for 0..components.count - 1 {
      name := slice("xyzw", VectorComponentIndex(components[it]), 1); // the members are xyzw, also for "rgba"
      if (isWrite) print_to_builder(*builder, "v.% = copy.%;\n",   name, slice("xyzw", it, 1));
      else         print_to_builder(*builder, "result.% = v.%;\n", slice("xyzw", it, 1), name);
   }
   return builder_to_string(*builder);
}

MESH_VERTICES_NAME                        :: "meshvertices";
MESH_PRIMITIVES_NAME                      :: "meshprimitives";
MESH_TRIANGLES_NAME                       :: "meshtriangles";
SET_MESH_OUTPUTS_NAME                     :: "SetMeshOutputs";
EMIT_MESH_TASKS_NAME                      :: "EmitMeshTasks";
MESH_PIPELINE_PUSH_DATA_VARIABLE_NAME     :: "__mesh_push_data__";   // this is not gonna be used by the user.
                                                                     // so i picked a name hoping that it is not gonna clash with other variables
RTX_PIPELINE_PUSH_DATA_VARIABLE_NAME      :: "__rtx_push_data__";
IMAGE_HEAP_VARIABLE_NAME                  :: "images";
SAMPLER_HEAP_VARIABLE_NAME                :: "samplers";
IMAGE_SAMPLE_FUNCTION_NAME                :: "ImageSample";
IMAGE_SAMPLE_3D_FUNCTION_NAME             :: "ImageSample3D";
IMAGE_SAMPLE_INT_FUNCTION_NAME            :: "ImageSamples32";
IMAGE_SAMPLE_UINT_FUNCTION_NAME           :: "ImageSampleu32";
IMAGE_SAMPLE_LOD_FUNCTION_NAME            :: "ImageSampleLod";
IMAGE_SAMPLE_LOD_INT_FUNCTION_NAME        :: "ImageSampleLods32";
IMAGE_SAMPLE_LOD_UINT_FUNCTION_NAME       :: "ImageSampleLodu32";
IMAGE_WRITE_FUNCTION_NAME                 :: "ImageWrite";
IMAGE_SAMPLE_BIAS_FUNCTION_NAME           :: "ImageSampleBias";
IMAGE_SAMPLE_GRAD_FUNCTION_NAME           :: "ImageSampleGrad";
IMAGE_GATHER_FUNCTION_NAME                :: "ImageGather";
IMAGE_GATHER_INT_FUNCTION_NAME            :: "ImageGathers32";
IMAGE_GATHER_UINT_FUNCTION_NAME           :: "ImageGatheru32";
IMAGE_SAMPLE_DREF_FUNCTION_NAME           :: "ImageSampleDref";
IMAGE_SAMPLE_DREF_LOD_FUNCTION_NAME       :: "ImageSampleDrefLod";
IMAGE_DREF_GATHER_FUNCTION_NAME           :: "ImageDrefGather";
IMAGE_QUERY_LOD_FUNCTION_NAME             :: "ImageQueryLod";
IMAGE_FETCH_FUNCTION_NAME                 :: "ImageFetch";
IMAGE_FETCH_INT_FUNCTION_NAME             :: "ImageFetchs32";
IMAGE_FETCH_UINT_FUNCTION_NAME            :: "ImageFetchu32";
IMAGE_QUERY_SIZE_LOD_FUNCTION_NAME        :: "ImageQuerySizeLod";
IMAGE_QUERY_LEVELS_FUNCTION_NAME          :: "ImageQueryLevels";
IMAGE_SAMPLE_LOD_3D_FUNCTION_NAME         :: "ImageSampleLod3D";
IMAGE_SAMPLE_LOD_INT_3D_FUNCTION_NAME     :: "ImageSampleLod3Ds32";
IMAGE_SAMPLE_LOD_UINT_3D_FUNCTION_NAME    :: "ImageSampleLod3Du32";
IMAGE_SAMPLE_BIAS_3D_FUNCTION_NAME        :: "ImageSampleBias3D";
IMAGE_SAMPLE_GRAD_3D_FUNCTION_NAME        :: "ImageSampleGrad3D";
IMAGE_QUERY_LOD_3D_FUNCTION_NAME          :: "ImageQueryLod3D";
IMAGE_FETCH_3D_FUNCTION_NAME              :: "ImageFetch3D";
IMAGE_QUERY_SIZE_LOD_3D_FUNCTION_NAME     :: "ImageQuerySizeLod3D";
IMAGE_QUERY_LEVELS_3D_FUNCTION_NAME       :: "ImageQueryLevels3D";
IMAGE_SAMPLE_CUBE_FUNCTION_NAME           :: "ImageSampleCube";
IMAGE_SAMPLE_LOD_CUBE_FUNCTION_NAME       :: "ImageSampleLodCube";
IMAGE_SAMPLE_LOD_INT_CUBE_FUNCTION_NAME   :: "ImageSampleLodCubes32";
IMAGE_SAMPLE_LOD_UINT_CUBE_FUNCTION_NAME  :: "ImageSampleLodCubeu32";
IMAGE_SAMPLE_BIAS_CUBE_FUNCTION_NAME      :: "ImageSampleBiasCube";
IMAGE_SAMPLE_GRAD_CUBE_FUNCTION_NAME      :: "ImageSampleGradCube";
IMAGE_GATHER_CUBE_FUNCTION_NAME           :: "ImageGatherCube";
IMAGE_GATHER_INT_CUBE_FUNCTION_NAME       :: "ImageGatherCubes32";
IMAGE_GATHER_UINT_CUBE_FUNCTION_NAME      :: "ImageGatherCubeu32";
IMAGE_SAMPLE_DREF_CUBE_FUNCTION_NAME      :: "ImageSampleDrefCube";
IMAGE_SAMPLE_DREF_LOD_CUBE_FUNCTION_NAME  :: "ImageSampleDrefLodCube";
IMAGE_DREF_GATHER_CUBE_FUNCTION_NAME      :: "ImageDrefGatherCube";
IMAGE_QUERY_LOD_CUBE_FUNCTION_NAME        :: "ImageQueryLodCube";
IMAGE_QUERY_SIZE_LOD_CUBE_FUNCTION_NAME   :: "ImageQuerySizeLodCube";
IMAGE_QUERY_LEVELS_CUBE_FUNCTION_NAME     :: "ImageQueryLevelsCube";
IMAGE_SAMPLE_ARRAY_FUNCTION_NAME          :: "ImageSampleArray";
IMAGE_SAMPLE_LOD_ARRAY_FUNCTION_NAME      :: "ImageSampleLodArray";
IMAGE_SAMPLE_LOD_INT_ARRAY_FUNCTION_NAME  :: "ImageSampleLodArrays32";
IMAGE_SAMPLE_LOD_UINT_ARRAY_FUNCTION_NAME :: "ImageSampleLodArrayu32";
IMAGE_SAMPLE_BIAS_ARRAY_FUNCTION_NAME     :: "ImageSampleBiasArray";
IMAGE_SAMPLE_GRAD_ARRAY_FUNCTION_NAME     :: "ImageSampleGradArray";
IMAGE_GATHER_ARRAY_FUNCTION_NAME          :: "ImageGatherArray";
IMAGE_GATHER_INT_ARRAY_FUNCTION_NAME      :: "ImageGatherArrays32";
IMAGE_GATHER_UINT_ARRAY_FUNCTION_NAME     :: "ImageGatherArrayu32";
IMAGE_SAMPLE_DREF_ARRAY_FUNCTION_NAME     :: "ImageSampleDrefArray";
IMAGE_SAMPLE_DREF_LOD_ARRAY_FUNCTION_NAME :: "ImageSampleDrefLodArray";
IMAGE_DREF_GATHER_ARRAY_FUNCTION_NAME     :: "ImageDrefGatherArray";
IMAGE_QUERY_LOD_ARRAY_FUNCTION_NAME       :: "ImageQueryLodArray";
IMAGE_FETCH_ARRAY_FUNCTION_NAME           :: "ImageFetchArray";
IMAGE_QUERY_SIZE_LOD_ARRAY_FUNCTION_NAME  :: "ImageQuerySizeLodArray";
IMAGE_QUERY_LEVELS_ARRAY_FUNCTION_NAME    :: "ImageQueryLevelsArray";
IMAGE_FETCH_MS_FUNCTION_NAME              :: "ImageFetchMS";
IMAGE_FETCH_INT_MS_FUNCTION_NAME          :: "ImageFetchMSs32";
IMAGE_FETCH_UINT_MS_FUNCTION_NAME         :: "ImageFetchMSu32";
IMAGE_QUERY_SIZE_MS_FUNCTION_NAME         :: "ImageQuerySizeMS";
IMAGE_QUERY_SAMPLES_FUNCTION_NAME         :: "ImageQuerySamples";
IMAGE_READ_FUNCTION_NAME                  :: "ImageRead";
IMAGE_READ_INT_FUNCTION_NAME              :: "ImageReads32";
IMAGE_READ_UINT_FUNCTION_NAME             :: "ImageReadu32";
IMAGE_WRITE_ARRAY_FUNCTION_NAME           :: "ImageWriteArray";
IMAGE_READ_ARRAY_FUNCTION_NAME            :: "ImageReadArray";
IMAGE_READ_INT_ARRAY_FUNCTION_NAME        :: "ImageReadArrays32";
IMAGE_READ_UINT_ARRAY_FUNCTION_NAME       :: "ImageReadArrayu32";
IMAGE_QUERY_SIZE_FUNCTION_NAME            :: "ImageQuerySize";
IMAGE_SAMPLE_1D_FUNCTION_NAME             :: "ImageSample1D";
IMAGE_SAMPLE_LOD_1D_FUNCTION_NAME         :: "ImageSampleLod1D";
IMAGE_SAMPLE_LOD_INT_1D_FUNCTION_NAME     :: "ImageSampleLod1Ds32";
IMAGE_SAMPLE_LOD_UINT_1D_FUNCTION_NAME    :: "ImageSampleLod1Du32";
IMAGE_SAMPLE_BIAS_1D_FUNCTION_NAME        :: "ImageSampleBias1D";
IMAGE_SAMPLE_GRAD_1D_FUNCTION_NAME        :: "ImageSampleGrad1D";
IMAGE_QUERY_LOD_1D_FUNCTION_NAME          :: "ImageQueryLod1D";
IMAGE_FETCH_1D_FUNCTION_NAME              :: "ImageFetch1D";
IMAGE_QUERY_SIZE_LOD_1D_FUNCTION_NAME     :: "ImageQuerySizeLod1D";
IMAGE_QUERY_LEVELS_1D_FUNCTION_NAME       :: "ImageQueryLevels1D";
IMAGE_SAMPLE_INT_1D_FUNCTION_NAME         :: "ImageSample1Ds32";
IMAGE_SAMPLE_UINT_1D_FUNCTION_NAME        :: "ImageSample1Du32";
IMAGE_SAMPLE_INT_3D_FUNCTION_NAME         :: "ImageSample3Ds32";
IMAGE_SAMPLE_UINT_3D_FUNCTION_NAME        :: "ImageSample3Du32";
IMAGE_SAMPLE_INT_CUBE_FUNCTION_NAME       :: "ImageSampleCubes32";
IMAGE_SAMPLE_UINT_CUBE_FUNCTION_NAME      :: "ImageSampleCubeu32";
IMAGE_SAMPLE_INT_ARRAY_FUNCTION_NAME      :: "ImageSampleArrays32";
IMAGE_SAMPLE_UINT_ARRAY_FUNCTION_NAME     :: "ImageSampleArrayu32";
IMAGE_FETCH_INT_1D_FUNCTION_NAME          :: "ImageFetch1Ds32";
IMAGE_FETCH_UINT_1D_FUNCTION_NAME         :: "ImageFetch1Du32";
IMAGE_FETCH_INT_3D_FUNCTION_NAME          :: "ImageFetch3Ds32";
IMAGE_FETCH_UINT_3D_FUNCTION_NAME         :: "ImageFetch3Du32";
IMAGE_FETCH_INT_ARRAY_FUNCTION_NAME       :: "ImageFetchArrays32";
IMAGE_FETCH_UINT_ARRAY_FUNCTION_NAME      :: "ImageFetchArrayu32";
IMAGE_SAMPLE_CUBE_ARRAY_FUNCTION_NAME     :: "ImageSampleCubeArray";
IMAGE_SAMPLE_LOD_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleLodCubeArray";
IMAGE_SAMPLE_LOD_INT_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleLodCubeArrays32";
IMAGE_SAMPLE_LOD_UINT_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleLodCubeArrayu32";
IMAGE_SAMPLE_INT_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleCubeArrays32";
IMAGE_SAMPLE_UINT_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleCubeArrayu32";
IMAGE_SAMPLE_BIAS_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleBiasCubeArray";
IMAGE_SAMPLE_GRAD_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleGradCubeArray";
IMAGE_GATHER_CUBE_ARRAY_FUNCTION_NAME     :: "ImageGatherCubeArray";
IMAGE_GATHER_INT_CUBE_ARRAY_FUNCTION_NAME :: "ImageGatherCubeArrays32";
IMAGE_GATHER_UINT_CUBE_ARRAY_FUNCTION_NAME :: "ImageGatherCubeArrayu32";
IMAGE_SAMPLE_DREF_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleDrefCubeArray";
IMAGE_SAMPLE_DREF_LOD_CUBE_ARRAY_FUNCTION_NAME :: "ImageSampleDrefLodCubeArray";
IMAGE_DREF_GATHER_CUBE_ARRAY_FUNCTION_NAME :: "ImageDrefGatherCubeArray";
IMAGE_QUERY_LOD_CUBE_ARRAY_FUNCTION_NAME  :: "ImageQueryLodCubeArray";
IMAGE_QUERY_SIZE_LOD_CUBE_ARRAY_FUNCTION_NAME :: "ImageQuerySizeLodCubeArray";
IMAGE_QUERY_LEVELS_CUBE_ARRAY_FUNCTION_NAME :: "ImageQueryLevelsCubeArray";
IMAGE_QUERY_SIZE_1D_FUNCTION_NAME         :: "ImageQuerySize1D";
IMAGE_QUERY_SIZE_3D_FUNCTION_NAME         :: "ImageQuerySize3D";
IMAGE_QUERY_SIZE_ARRAY_FUNCTION_NAME      :: "ImageQuerySizeArray";
IMAGE_SAMPLE_OFFSET_FUNCTION_NAME         :: "ImageSampleOffset";
IMAGE_SAMPLE_LOD_OFFSET_FUNCTION_NAME     :: "ImageSampleLodOffset";
IMAGE_SAMPLE_LOD_OFFSET_INT_FUNCTION_NAME :: "ImageSampleLodOffsets32";
IMAGE_SAMPLE_LOD_OFFSET_UINT_FUNCTION_NAME :: "ImageSampleLodOffsetu32";
IMAGE_SAMPLE_OFFSET_INT_FUNCTION_NAME     :: "ImageSampleOffsets32";
IMAGE_SAMPLE_OFFSET_UINT_FUNCTION_NAME    :: "ImageSampleOffsetu32";
IMAGE_SAMPLE_BIAS_OFFSET_FUNCTION_NAME    :: "ImageSampleBiasOffset";
IMAGE_SAMPLE_GRAD_OFFSET_FUNCTION_NAME    :: "ImageSampleGradOffset";
IMAGE_GATHER_OFFSET_FUNCTION_NAME         :: "ImageGatherOffset";
IMAGE_GATHER_OFFSET_INT_FUNCTION_NAME     :: "ImageGatherOffsets32";
IMAGE_GATHER_OFFSET_UINT_FUNCTION_NAME    :: "ImageGatherOffsetu32";
IMAGE_SAMPLE_DREF_OFFSET_FUNCTION_NAME    :: "ImageSampleDrefOffset";
IMAGE_SAMPLE_DREF_LOD_OFFSET_FUNCTION_NAME :: "ImageSampleDrefLodOffset";
IMAGE_DREF_GATHER_OFFSET_FUNCTION_NAME    :: "ImageDrefGatherOffset";
IMAGE_SAMPLE_OFFSET_1D_FUNCTION_NAME      :: "ImageSampleOffset1D";
IMAGE_SAMPLE_LOD_OFFSET_1D_FUNCTION_NAME  :: "ImageSampleLodOffset1D";
IMAGE_SAMPLE_LOD_OFFSET_INT_1D_FUNCTION_NAME :: "ImageSampleLodOffset1Ds32";
IMAGE_SAMPLE_LOD_OFFSET_UINT_1D_FUNCTION_NAME :: "ImageSampleLodOffset1Du32";
IMAGE_SAMPLE_OFFSET_INT_1D_FUNCTION_NAME  :: "ImageSampleOffset1Ds32";
IMAGE_SAMPLE_OFFSET_UINT_1D_FUNCTION_NAME :: "ImageSampleOffset1Du32";
IMAGE_SAMPLE_BIAS_OFFSET_1D_FUNCTION_NAME :: "ImageSampleBiasOffset1D";
IMAGE_SAMPLE_GRAD_OFFSET_1D_FUNCTION_NAME :: "ImageSampleGradOffset1D";
IMAGE_SAMPLE_OFFSET_3D_FUNCTION_NAME      :: "ImageSampleOffset3D";
IMAGE_SAMPLE_LOD_OFFSET_3D_FUNCTION_NAME  :: "ImageSampleLodOffset3D";
IMAGE_SAMPLE_LOD_OFFSET_INT_3D_FUNCTION_NAME :: "ImageSampleLodOffset3Ds32";
IMAGE_SAMPLE_LOD_OFFSET_UINT_3D_FUNCTION_NAME :: "ImageSampleLodOffset3Du32";
IMAGE_SAMPLE_OFFSET_INT_3D_FUNCTION_NAME  :: "ImageSampleOffset3Ds32";
IMAGE_SAMPLE_OFFSET_UINT_3D_FUNCTION_NAME :: "ImageSampleOffset3Du32";
IMAGE_SAMPLE_BIAS_OFFSET_3D_FUNCTION_NAME :: "ImageSampleBiasOffset3D";
IMAGE_SAMPLE_GRAD_OFFSET_3D_FUNCTION_NAME :: "ImageSampleGradOffset3D";
IMAGE_SAMPLE_OFFSET_ARRAY_FUNCTION_NAME   :: "ImageSampleOffsetArray";
IMAGE_SAMPLE_LOD_OFFSET_ARRAY_FUNCTION_NAME :: "ImageSampleLodOffsetArray";
IMAGE_SAMPLE_LOD_OFFSET_INT_ARRAY_FUNCTION_NAME :: "ImageSampleLodOffsetArrays32";
IMAGE_SAMPLE_LOD_OFFSET_UINT_ARRAY_FUNCTION_NAME :: "ImageSampleLodOffsetArrayu32";
IMAGE_SAMPLE_OFFSET_INT_ARRAY_FUNCTION_NAME :: "ImageSampleOffsetArrays32";
IMAGE_SAMPLE_OFFSET_UINT_ARRAY_FUNCTION_NAME :: "ImageSampleOffsetArrayu32";
IMAGE_SAMPLE_BIAS_OFFSET_ARRAY_FUNCTION_NAME :: "ImageSampleBiasOffsetArray";
IMAGE_SAMPLE_GRAD_OFFSET_ARRAY_FUNCTION_NAME :: "ImageSampleGradOffsetArray";
IMAGE_GATHER_OFFSET_ARRAY_FUNCTION_NAME   :: "ImageGatherOffsetArray";
IMAGE_GATHER_OFFSET_INT_ARRAY_FUNCTION_NAME :: "ImageGatherOffsetArrays32";
IMAGE_GATHER_OFFSET_UINT_ARRAY_FUNCTION_NAME :: "ImageGatherOffsetArrayu32";
IMAGE_SAMPLE_DREF_OFFSET_ARRAY_FUNCTION_NAME :: "ImageSampleDrefOffsetArray";
IMAGE_SAMPLE_DREF_LOD_OFFSET_ARRAY_FUNCTION_NAME :: "ImageSampleDrefLodOffsetArray";
IMAGE_DREF_GATHER_OFFSET_ARRAY_FUNCTION_NAME :: "ImageDrefGatherOffsetArray";
COMPUTE_PIPELINE_PUSH_DATA_VARIABLE_NAME  :: "__compute_push_data__";
TRACE_RAY_FUNCTION_NAME                   :: "TraceRay";
TLAS_PARAMETER_NAME                       :: "tlas";   // see GenerateTlasFromAddress
WORKGROUP_BARRIER_FUNCTION_NAME           :: "WorkgroupBarrier";         // OpControlBarrier with workgroup scope, like AllMemoryBarrierWithGroupSync() in hlsl
SUBGROUP_BARRIER_FUNCTION_NAME            :: "SubgroupBarrier";          // OpControlBarrier with subgroup scope, like subgroupBarrier() in glsl
SUBGROUP_CLOCK_FUNCTION_NAME              :: "SubgroupClock";            // OpReadClockKHR with subgroup scope
DEVICE_CLOCK_FUNCTION_NAME                :: "DeviceClock";              // OpReadClockKHR with device scope
IGNORE_INTERSECTION_FUNCTION_NAME         :: "IgnoreIntersection";       // OpIgnoreIntersectionKHR, any hit shaders
TERMINATE_RAY_FUNCTION_NAME               :: "TerminateRay";             // OpTerminateRayKHR, any hit shaders
REPORT_INTERSECTION_FUNCTION_NAME         :: "ReportIntersection";       // OpReportIntersectionKHR, intersection shaders
EXECUTE_CALLABLE_FUNCTION_NAME            :: "ExecuteCallable";          // OpExecuteCallableKHR
DEBUG_PRINT_FUNCTION_NAME                 :: "DebugPrint";               // OpExtInst DebugPrintf of NonSemantic.DebugPrintf
DISCARD_FUNCTION_NAME                     :: "discard";                  // OpDemoteToHelperInvocation, like discard in hlsl
ATOMIC_LOAD_FUNCTION_NAME                 :: "AtomicLoad";
ATOMIC_STORE_FUNCTION_NAME                :: "AtomicStore";
ATOMIC_ADD_FUNCTION_NAME                  :: "AtomicAdd";
ATOMIC_MIN_FUNCTION_NAME                  :: "AtomicMin";
ATOMIC_MAX_FUNCTION_NAME                  :: "AtomicMax";
ATOMIC_AND_FUNCTION_NAME                  :: "AtomicAnd";
ATOMIC_OR_FUNCTION_NAME                   :: "AtomicOr";
ATOMIC_XOR_FUNCTION_NAME                  :: "AtomicXor";
ATOMIC_EXCHANGE_FUNCTION_NAME             :: "AtomicExchange";
ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME     :: "AtomicCompareExchange";
IMAGE_ATOMIC_LOAD_FUNCTION_NAME           :: "ImageAtomicLoad";
IMAGE_ATOMIC_STORE_FUNCTION_NAME          :: "ImageAtomicStore";
IMAGE_ATOMIC_ADD_FUNCTION_NAME            :: "ImageAtomicAdd";
IMAGE_ATOMIC_MIN_FUNCTION_NAME            :: "ImageAtomicMin";
IMAGE_ATOMIC_MAX_FUNCTION_NAME            :: "ImageAtomicMax";
IMAGE_ATOMIC_AND_FUNCTION_NAME            :: "ImageAtomicAnd";
IMAGE_ATOMIC_OR_FUNCTION_NAME             :: "ImageAtomicOr";
IMAGE_ATOMIC_XOR_FUNCTION_NAME            :: "ImageAtomicXor";
IMAGE_ATOMIC_EXCHANGE_FUNCTION_NAME       :: "ImageAtomicExchange";
IMAGE_ATOMIC_COMPARE_EXCHANGE_FUNCTION_NAME :: "ImageAtomicCompareExchange";

// qualifiers
FUNCTION_QUALIFIER                        :: "function";
PHYSICAL_STORAGE_BUFFER_QUALIFIER         :: "physical";
RAY_PAYLOAD_QUALIFIER                     :: "payload";
INCOMING_RAY_PAYLOAD_QUALIFIER            :: "payloadin"; // IncomingRayPayloadKHR
WORKGROUP_QUALIFIER                       :: "workgroup"; // Workgroup storage class, shared by the invocations of a workgroup
TASK_PAYLOAD_QUALIFIER                    :: "taskpayload"; // TaskPayloadWorkgroupEXT, what a task shader gives to the mesh shaders it launches. the same note in both, it is read only in the mesh shader
HIT_ATTRIBUTE_QUALIFIER                   :: "hitattribute";   // HitAttributeKHR. the barycentrics of a triangle hit, or what an intersection shader reports
CALLABLE_DATA_QUALIFIER                   :: "callabledata";   // CallableDataKHR. the data ExecuteCallable gives to the callable shader
INCOMING_CALLABLE_DATA_QUALIFIER          :: "callabledatain"; // IncomingCallableDataKHR. the data of a callable shader
HIT_OBJECT_ATTRIBUTE_QUALIFIER            :: "hitobjectattribute"; // HitObjectAttributeEXT. the hit attributes of a hit object (HitObjectRecordFromQuery, HitObjectGetAttributes)

MeshPipelinePushData :: struct {
   taskData:      *void;
   meshData:      *void;
   fragmentData:  *void;
}

RtxPipelinePushData :: struct {
   rgenData:   *void;
   rchitData:  *void;
   rmissData:  *void;
   rahitData:  *void;
   rintData:   *void;
   rcallData:  *void;
}

ComputePipelinePushData :: struct {
   computeData: *void;
}

#insert #run sprint("%: MeshPipelinePushData; @%", MESH_PIPELINE_PUSH_DATA_VARIABLE_NAME, INTRINSIC_NOTE_NAME);
#insert #run sprint("%: RtxPipelinePushData; @%", RTX_PIPELINE_PUSH_DATA_VARIABLE_NAME, INTRINSIC_NOTE_NAME);
#insert #run sprint("%: ComputePipelinePushData; @%", COMPUTE_PIPELINE_PUSH_DATA_VARIABLE_NAME, INTRINSIC_NOTE_NAME);

__Sampler__ :: struct { } // OpTypeSampler
__Image__ :: struct { } // base type for what OpTypeImage returns. i dont use this.
                        // this is here to make the jai compiler happy. so it typechecks and stuff.
                        // i use TypeInfoImage.
                        //       - apila, 03/05/26
__TLAS__ :: struct { } // OpTypeAccelerationStructureKHR

