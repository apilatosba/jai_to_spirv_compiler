// operator procedures of structs, they must never be silently replaced by a builtin operator

#scope_file

operator - :: (a: KV) -> KV { return a; }
operator ! :: (a: KV) -> bool { return true; }
operator + :: (a: KV, b: KV) -> KV { return a; }
operator == :: (a: KV, b: KV) -> bool { return false; }
operator [] :: (a: KV, i: int) -> s32 { return a.x * 100; }
operator []= :: (a: *KV, i: int, v: s32) { a.x = v; }
operator + :: (a: KV, b: s32) -> KV { return a; }
KV :: struct { x: s32 = 3; }
KA :: struct { x: [4] s32; }
operator [] :: (a: KA, i: int) -> s32 { return a.x[3 - i]; }
operator *[] :: (a: *KA, i: int) -> *s32 { return *a.x[3 - i]; }

#scope_export

StructOperators_L1 :: (data: *TestData) {
   a: KV;
   b := -a;
   Out(data, b.x);
} @compileerror @"operator - of KV is not supported. (an operator procedure cant be used eith"

StructOperators_L2 :: (data: *TestData) {
   a: KV;
   Out(data, !a);
} @compileerror @"operator ! of KV is not supported. (an operator procedure cant be used eith"

StructOperators_L3 :: (data: *TestData) {
   a: KV;
   Out(data, a == a);
} @compileerror @"operator IS_EQUAL on KV and KV is an operator procedure. they are not suppo"

StructOperators_L4 :: (data: *TestData) {
   a: KV;
   a[2] = 5;
   Out(data, a.x);
} @compileerror @"[] of KV is not supported. (an operator procedure cant be used either, the "

StructOperators_L5 :: (data: *TestData) {
   a: KV;
   a += 5;
   Out(data, a.x);
} @compileerror @"an integer literal cant be of type KV. (an operator procedure cant be used "

StructOperators_L6 :: (data: *TestData) {
   a: KV;
   a = a + a;
   Out(data, a.x);
} @compileerror @"operator + on KV and KV is an operator procedure. they are not supported be"

StructOperators_L7 :: (data: *TestData) {
   a: KA;
   a.x[0] = 5;
   Out(data, a[3]);
} @compileerror @"[] of KA is not supported. (an operator procedure cant be used either, the "

StructOperators_L8 :: (data: *TestData) {
   a: KA;
   p := *a[1];
   p.* = 6;
   Out(data, a.x[2]);
} @compileerror @"[] of KA is not supported. (an operator procedure cant be used either, the "

StructOperators_L9 :: (data: *TestData) {
   a: KA;
   a[1] += 6;
   Out(data, a.x[2]);
} @compileerror @"[] of KA is not supported. (an operator procedure cant be used either, the "

StructOperators_L10 :: (data: *TestData) {
   x := data.u[3];
   Out(data, x <<< 3);
} @compileerror @"operator ROTATE_LEFT is not supported in a shader"

StructOperators_L11 :: (data: *TestData) {
   a: KV;
   Out(data, a != a);
} @compileerror @"operator IS_NOT_EQUAL on KV and KV is an operator procedure. they are not s"
