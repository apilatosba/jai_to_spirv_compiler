// operators declared on enums and distinct types (jai ignores them), matrices and structs with operator []

#scope_file

operator * :: (a: f32x3, b: mat3) -> f32x3 { return .{1, 2, 3}; }
operator [] :: (a: KV, i: int) -> s32 { return a.x * 100; }
operator *[] :: (a: *KW, i: int) -> *s32 { return *a.y; }
operator - :: (a: KD) -> KD { return xx 77; }
operator + :: (a: KD, b: KD) -> KD { return xx 5; }
operator == :: (a: KD, b: KD) -> bool { return false; }
operator + :: (a: KFD, b: KFD) -> KFD { return a; }
operator < :: (a: KE, b: KE) -> bool { return true; }
KD :: #type,distinct s32;
KFD :: #type,distinct f32x3;
KE :: enum { A; B; }
KV :: struct { x: s32 = 3; }
KW :: struct { x: s32 = 3; y: s32 = 9; }

#scope_export

Operators_K1 :: (data: *TestData) {
   m: mat3;
   r := f32x3.{ 4, 5, 6 } * m;
   OutF(data, r.x);
} @compileerror @"operator * of f32x3 and f32x3x3 is not supported"

Operators_K2 :: (data: *TestData) {
   a: KV;
   Out(data, a[2]);
} @compileerror @"[] of KV is not supported. (an operator procedure cant be used either, the "

Operators_K3 :: (data: *TestData) {
   a: KD = xx data.i[3];
   a = -a;
   Out(data, cast(s32) a);
} @compileerror @"KD is a distinct type, literals, casts and operators of distinct types are "

Operators_K4 :: (data: *TestData) {
   a: KD = xx data.i[3];
   a = a + a;
   Out(data, cast(s32) a);
} @compileerror @"KD is a distinct type, literals, casts and operators of distinct types are "

Operators_K5 :: (data: *TestData) {
   a: KD = xx data.i[3];
   Out(data, a == a);
} @compileerror @"KD is a distinct type, literals, casts and operators of distinct types are "

Operators_K6 :: (data: *TestData) {
   a: KFD;
   b: f32x3 = .{1,2,3};
} @compileerror @"the type KFD is not supported in a shader. a distinct type can only be a di"

Operators_K7 :: (data: *TestData) {
   a := cast(KE) data.i[1];
   Out(data, a < .A);
} @gputest

Operators_K8 :: (data: *TestData) {
   p := cast(*KW) data.memory;
   p.y = 5;
   Out(data, p.*[2]);
} @compileerror @"[] of KW is not supported. (an operator procedure cant be used either, the "

Operators_K9 :: (data: *TestData) {
   a: KD = xx data.i[3];
   a += a;
   Out(data, cast(s32) a);
} @compileerror @"KD is a distinct type, literals, casts and operators of distinct types are "
