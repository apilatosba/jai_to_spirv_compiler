// #type,isa is its type, #type,distinct can only be stored

#scope_file

Deg :: #type,distinct f32;
Id :: #type,distinct u32;
Isa :: #type,isa u32;
IsaF :: #type,isa f32;
Sid :: #type,distinct s32;
Vd :: #type,distinct f32x3;
DS :: struct { d: Deg; i: Id; s: Isa; }

#scope_export

Variants_T1 :: (data: *TestData) {
   a: Id = 5;
   b := a + cast(Id) data.u[3];
   Out(data, cast(u32) b);
} @compileerror @"Id is a distinct type, literals, casts and operators of distinct types are "

Variants_T2 :: (data: *TestData) {
   a := cast(Id) data.ubig;
   b := a / 3;
   Out(data, cast(u32) b);
   Out(data, a > 7);
   Out(data, cast(u32) (a >> 3));
   Out(data, cast(u32)(a % 7));
} @compileerror @"Id is a distinct type, literals, casts and operators of distinct types are "

Variants_T3 :: (data: *TestData) {
   a: Deg = 1.5;
   b := a * cast(Deg) data.f[2];
   OutF(data, cast(f32) b);
   c := -b;
   OutF(data, cast(f32) c);
} @compileerror @"Deg is a distinct type, literals, casts and operators of distinct types are"

Variants_T4 :: (data: *TestData) {
   a: Isa = 5;
   b: u32 = a;
   c := a / 2;
   Out(data, b);
   Out(data, c);
   d := cast(Isa) data.ubig;
   Out(data, d / 3);
   Out(data, d > 4);
   Out(data, cast(f32) d > 1.0);
} @gputest

Variants_T5 :: (data: *TestData) {
   a := cast(Sid) data.i[3];
   b := cast(f32) a;
   OutF(data, b);
   c := cast(Sid) data.f[4];
   Out(data, cast(s32) c);
   a = -a;
   Out(data, cast(s32) (a >> 1));
   Out(data, cast(s32)(a / 2));
   Out(data, a < 0);
} @compileerror @"Sid is a distinct type, literals, casts and operators of distinct types are"

Variants_T6 :: (data: *TestData) {
   s: DS;
   s.d = 3.0;
   s.i = 9;
   s.s = 4;
   p := cast(*DS) data.memory;
   p.* = s;
   OutF(data, cast(f32) p.d);
   Out(data, cast(u32) p.i);
   Out(data, p.s);
} @compileerror @"Deg is a distinct type, literals, casts and operators of distinct types are"

Variants_T7 :: (data: *TestData) {
   a: IsaF = 2;
   b: f32 = a;
   c := a * b;
   OutF(data, c);
   OutF(data, sqrt(a));
   OutF(data, max(a, 3.0));
} @gputest

Variants_T8 :: (data: *TestData) {
   K : Id : 0xFFFF_FFF0;
   a := K;
   Out(data, cast(u32) a);
   Out(data, cast(u64) a);
   L :: K / 16;
   Out(data, cast(u32) L);
} @compileerror @"Id is a distinct type, literals, casts and operators of distinct types are "

Variants_T9 :: (data: *TestData) {
   a := cast(Id) data.u[5];
   for 0..a Out(data, cast(u32) it);
   if a == {
      case 5;
      Out(data, 50);
      case;
      Out(data, 1);
   }
   arr: [8] s32;
   arr[a] = 4;
   Out(data, arr[5]);
} @compileerror @"Id is a distinct type, literals, casts and operators of distinct types are "

Variants_T10 :: (data: *TestData) {
   v: Vd = .{1, 2, 3};
   OutF(data, v.y);
} @compileerror @"Vd has no members in a shader"

Variants_T11 :: (data: *TestData) {
   a := cast(Id) data.ubig;
   b := cast(s64) a;
   Out(data, b);
   c := cast(Id) data.i[3];
   Out(data, cast(u32) c);
   d := cast(f32) a;
   OutF(data, d);
   e := cast(Id) data.f[3];
   Out(data, cast(u32) e);
   f := cast(bool) a;
   Out(data, f);
} @compileerror @"Id is a distinct type, literals, casts and operators of distinct types are "
