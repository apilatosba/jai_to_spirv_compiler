// bools in memory. a bool is a byte in jai, OpTypeBool has no size

#scope_file

BS :: struct { a: s32; b: bool; c: bool; d: s16; v: bool3; e: [3] bool; }
BU :: union { b: bool; x: u8; y: u32; }
BN :: struct { i: BS; f: bool = true; }
NBS :: (x: s32) -> bool, s32, bool { return x > 2, x, x < 5; }
NBP :: (b: *bool) { b.* = !b.*; }
NBT :: (b: bool, v: bool3) -> bool { return b && v.y; }
MB :: (b: *bool, x: bool, caller := #scope_caller) #expand { b.* = b.* ^ x; caller.Out(caller.data, xx b.*); }

#scope_export

Bools_B1 :: (data: *TestData) {
   p := cast(*BS) data.memory;
   p.a = -1;
   p.d = -1;
   p.b = true;
   Out(data, p.b);
   Out(data, p.c);
   Out(data, p.d);
   Out(data, p.a);
   p.c = !p.c;
   p.b = p.c && !p.b;
   Out(data, p.b);
   Out(data, p.c);
} @gputest

Bools_B2 :: (data: *TestData) {
   p := cast(*BS) data.memory;
   p.v = .{true, false, true};
   Out(data, p.v.x);
   Out(data, p.v.y);
   p.v.y = true;
   p.v.x = false;
   w := p.v;
   Out(data, w.y);
   Out(data, w.x);
   p.e[data.i[1]] = true;
   for p.e Out(data, it);
   q := p.*;
   Out(data, q.e[1]);
   Out(data, q.v.z);
   q.v.z = false;
   p.* = q;
   Out(data, p.v.z);
} @gputest

Bools_B3 :: (data: *TestData) {
   a, b, c := NBS(data.i[3]);
   Out(data, a);
   Out(data, b);
   Out(data, c);
   p := cast(*BS) data.memory;
   p.b, p.a, p.c = NBS(data.i[1]);
   Out(data, p.b);
   Out(data, p.c);
} @gputest

Bools_B4 :: (data: *TestData) {
   x := data.yes;
   NBP(*x);
   Out(data, x);
   s: BS;
   NBP(*s.c);
   NBP(*s.e[data.i[2]]);
   Out(data, s.c);
   Out(data, s.e[2]);
   Out(data, s.e[1]);
} @gputest

Bools_B5 :: (data: *TestData) {
   x := data.yes;
   MB(*x, true);
   MB(*x, data.yes);
   MB(*data.no, data.yes);
   s: BS;
   MB(*s.b, true);
} @compileerror @"operator ^ of bool is not supported"

Bools_B6 :: (data: *TestData) {
   a: [4] bool;
   a[data.i[2]] = data.yes;
   for a Out(data, it);
   for * a it.* = !it.*;
   for a Out(data, it);
} @gputest

Bools_B7 :: (data: *TestData) {
   v: [] bool;
   v.data = cast(*bool) data.memory;
   v.count = 5;
   v[3] = true;
   for v {
      Out(data, it);
   }
   for * v it.* = !it.*;
   for v Out(data, it);
} @gputest

Bools_B8 :: (data: *TestData) {
   p := cast(*BU) data.memory;
   p.y = 0xFFFF_FF00;
   Out(data, p.b);
   p.b = true;
   Out(data, p.y);
   Out(data, cast(s32) p.x);
   p.x = 0;
   Out(data, p.b);
} @gputest

Bools_B9 :: (data: *TestData) {
   u: BU;
   u.y = 0;
   u.b = true;
   Out(data, cast(s32) u.x);
   u.x = 0;
   Out(data, u.b);
} @gputest

Bools_B10 :: (data: *TestData) {
   n: BN;
   Out(data, n.f);
   n.i.v.y = data.yes;
   Out(data, NBT(n.f, n.i.v));
   p := cast(*BN) data.memory;
   p.* = n;
   Out(data, p.f);
   Out(data, p.i.v.y);
   Out(data, p.i.v.x);
   m: [2] BN;
   Out(data, m[data.i[1]].f);
   p.* = .{};
   Out(data, p.f);
   Out(data, p.i.v.y);
} @gputest

Bools_B11 :: (data: *TestData) {
   data.yes &= data.no;
   Out(data, data.yes);
   data.yes |= true;
   Out(data, data.yes);
   data.yes ^= true;
   Out(data, data.yes);
   x := ifx data.i[1] == 1 data.no else data.yes;
   Out(data, x);
   y := cast(s32) data.no + 2;
   Out(data, y);
   z := cast(bool) data.i[5];
   data.no = z;
   Out(data, data.no);
   data.no = cast(bool) data.i[0];
   Out(data, data.no);
} @compileerror @"operator & of bool is not supported"

Bools_B12 :: (data: *TestData) {
   K :: BS.{ b = true, v = .{false, true, false} };
   p := cast(*BS) data.memory;
   p.* = K;
   Out(data, p.b);
   Out(data, p.c);
   Out(data, p.v.y);
   T :: bool.[true, false, true, true];
   for T Out(data, it);
   Out(data, T[data.i[1]]);
   Out(data, T[data.i[3]]);
} @gputest

Bools_B13 :: (data: *TestData) {
   a := data.yes;
   b := data.no;
   Out(data, a == b);
   Out(data, a != b);
   Out(data, data.yes == data.no);
   p := cast(*[4] bool) data.memory;
   q := p.*;
   q[1] = true;
   p.* = q;
   Out(data, p.*[1]);
   Out(data, p.*[data.i[2]]);
   if p.*[1] Out(data, 77);
   while !p.*[2] {
      p.*[2] = true;
      Out(data, 5);
   }
} @gputest

Bools_B14 :: (data: *TestData) {
   v := bool3.{data.yes, data.no, data.yes};
   v.y = data.yes;
   Out(data, v.y);
   v.x = data.no;
   Out(data, v.x);
   a, b := v.x, v.y;
   b, a = a, b;
   Out(data, a);
   Out(data, b);
} @gputest

Bools_B15 :: (data: *TestData) {
   p := *data.no;
   for 0..3 {
      p.* = !p.*;
      Out(data, p.*);
   }
   p2 := *data.yes;
   t := p.*;
   p.* = p2.*;
   p2.* = t;
   Out(data, data.yes);
   Out(data, data.no);
} @gputest

// each component alone, none and all of them. from locals, from memory, and from a part of a vector
Bools_Any :: (data: *TestData) {
   using spirvIntrinsics;
   for i: 0..15 {
      bits := data.i[i];
      v := bool4.{ (bits & 1) != 0, (bits & 2) != 0, (bits & 4) != 0, (bits & 8) != 0 };
      Out(data, any(v));
      Out(data, any(v.xyz));
      Out(data, any(v.zw));

      p := cast(*BS) data.memory;
      p.v = v.yzw;
      Out(data, any(p.v));
      if !any(p.v.xy)  Out(data, i);
   }
   Out(data, any(bool2.{ data.no, data.yes }) && !any(bool3.{}));
} @gputest

Bools_All :: (data: *TestData) {
   using spirvIntrinsics;
   for i: 0..15 {
      bits := data.i[i];
      v := bool4.{ (bits & 1) != 0, (bits & 2) != 0, (bits & 4) != 0, (bits & 8) != 0 };
      Out(data, all(v));
      Out(data, all(v.xyz));
      Out(data, all(v.zw));

      p := cast(*BS) data.memory;
      p.v = v.yzw;
      Out(data, all(p.v));
      if !all(p.v.xy)  Out(data, i);
   }
   Out(data, all(bool2.{ data.yes, data.yes }) && !all(bool3.{ data.yes, data.no, data.yes }));
} @gputest
