// a, b += x, y;    more than one target in one assignment

#scope_file

AIndex :: (data: *TestData, i: s32) -> s32 { data.count += 1; data.out[data.count] = 1000 + i; return i; }
AValue :: (data: *TestData, x: s32) -> s32 { data.count += 1; data.out[data.count] = 2000 + x; return x; }
ATwo :: (data: *TestData, x: s32) -> s32, s32 { data.count += 1; data.out[data.count] = 3000 + x; return x + 1, x + 2; }
AThree :: (x: s32) -> s32, u8, f32 { return x + 1, 200, 0.5; }
AVectors :: (v: f32x4) -> f32x2, f32x2, f32 { return v.zw, v.xy, v.x; }
AMacro :: (x: s32) -> s32 #expand { return x * 3; }
AShow :: (data: *TestData, v: f32x4) { OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w); }
AVector :: (data: *TestData, i: s32) -> f32x4 { return f32x4.{ data.f[i], data.f[i + 1], data.f[i + 2], data.f[i + 3] }; }

AFlags :: enum_flags u32 { A; B; C; D; }
AInner :: struct { count: s32; weight: f32 = 2; }
AOuter :: struct { inner: [2] AInner; using color: f32x4; }
AUserType :: struct { x: s32; }
operator + :: (a: AUserType, b: s32) -> AUserType { return .{ a.x + b }; }

MLogical :: (data: *TestData, id: s32, value: bool) -> bool { Out(data, id); return value; }
MLogicalTwo :: (data: *TestData) -> bool, bool { Out(data, 5); return data.yes, data.no; }

#scope_export

aShared: [4] s32; @workgroup

MultipleAssignment_Operators :: (data: *TestData) {
   a := data.i[7]; b := data.n[5];
   a, b += 3, data.i[2];        Out(data, a); Out(data, b);
   a, b -= data.i[1], 9;        Out(data, a); Out(data, b);
   a, b *= data.i[3], 5;        Out(data, a); Out(data, b);
   a, b /= 2, data.i[4];        Out(data, a); Out(data, b);
   a, b %= data.i[5], 7;        Out(data, a); Out(data, b);
   a, b |= 24, data.i[9];       Out(data, a); Out(data, b);
   a, b &= data.i[13], 0xff;    Out(data, a); Out(data, b);
   a, b ^= 5, data.i[6];        Out(data, a); Out(data, b);
   a, b <<= data.i[2], 3;       Out(data, a); Out(data, b);
   a, b >>= 1, data.i[1];       Out(data, a); Out(data, b);
   x := data.f[3]; y := data.f[4];
   x, y += 1, 0.5;  x, y *= y, x;  x, y /= 2, data.f[1];  x, y -= 0.25, x;
   OutF(data, x); OutF(data, y);
} @gputest

// all the values are evaluated before the first target changes, and a target is loaded just before it is stored
MultipleAssignment_Order :: (data: *TestData) {
   a := data.i[4]; b := data.i[9];
   a, b += b, a;                Out(data, a); Out(data, b);
   a, a += 1, 2;                Out(data, a);
   a, a, b *= 2, 3, a;          Out(data, a); Out(data, b);
   array: [4] s32;
   array[AIndex(data, 1)], array[AIndex(data, 2)] += AValue(data, 5), AValue(data, 6);
   array[AIndex(data, 1)], array[AIndex(data, 1)] -= AValue(data, 1), AValue(data, 2);
   for array  Out(data, it);
   i := data.i[1];
   i, array[i] += 1, 10;        // the index is evaluated after i has changed
   for array  Out(data, it);
} @gputest

MultipleAssignment_Vectors :: (data: *TestData) {
   v := AVector(data, 1); w := AVector(data, 5);
   v, w += w, v;                AShow(data, v); AShow(data, w);
   v, w *= 2, w;                AShow(data, v); AShow(data, w);
   v.x, v.z += w.x, w.y;        AShow(data, v);
   v.xy, w.zw -= w.yz, v.xy;    AShow(data, v); AShow(data, w);
   v.xy, v.yz *= v.yz, v.xy;    AShow(data, v);
   v.rgb, v.a += 1, 2;          AShow(data, v);
   v.xy, w.zw, v.w += AVectors(w);  AShow(data, v); AShow(data, w);
   v.xy, w.yzw += data.f[2];    AShow(data, v); AShow(data, w);
   i := s32x2.{ data.i[1], data.i[2] }; j := s32x2.{ data.i[3], data.i[4] };
   i, j += j, i.x;              Out(data, i.x); Out(data, i.y); Out(data, j.x); Out(data, j.y);
} @gputest

// one value for all the targets, it is evaluated once
MultipleAssignment_OneValue :: (data: *TestData) {
   a := data.i[4]; b := data.i[9]; c := data.i[2];
   a, b, c += 5;                Out(data, a); Out(data, b); Out(data, c);
   a, b, c += a + 0;            Out(data, a); Out(data, b); Out(data, c);
   b, c, a += a;                Out(data, a); Out(data, b); Out(data, c); // a is the last one, so its new value isnt used
   a, b = a;                    Out(data, b); b += 3;
   array := s32.[a, b, c];
   array[0], array[1], array[2] -= array[0]; for array  Out(data, it);
   a, b *= data.i[AIndex(data, 3)];  Out(data, a); Out(data, b);
   a, b = data.i[AIndex(data, 6)];   Out(data, a); Out(data, b);
   a, b = 9;                    Out(data, a); Out(data, b);
   a, b = b + c;                Out(data, a); Out(data, b);
   x := data.f[1]; d: f64 = data.f[2];
   x, d += 0.1;                 OutF(data, x); OutD(data, d);
   d, x += 0.1;                 OutF(data, x); OutD(data, d);
   a, x += 1;                   Out(data, a); OutF(data, x);
   x, a -= 2;                   Out(data, a); OutF(data, x);
   v := AVector(data, 1); w := AVector(data, 2);
   u := v;
   v, w *= u;                   AShow(data, v); AShow(data, w);
   w, v += v;                   AShow(data, v); AShow(data, w);
   v.x, w.y, v.z *= v.x;        AShow(data, v); AShow(data, w);
   v, x += 2;                   AShow(data, v); OutF(data, x);
} @gputest

MultipleAssignment_Calls :: (data: *TestData) {
   a := data.i[4]; b := data.i[9];
   a, b += ATwo(data, a);       Out(data, a); Out(data, b);
   a, b -= ATwo(data, a), 3;    Out(data, a); Out(data, b); // only the first value of the call
   a, b *= AMacro(b), AMacro(a); Out(data, a); Out(data, b);
   a += ATwo(data, 1);          Out(data, a);
   wide: s64 = 1; small: u8 = cast(u8) data.i[3]; f: f32 = 1;
   wide, small, f += AThree(data.i[5]);
   Out(data, wide); Out(data, cast(s64) small); OutF(data, f);
} @gputest

// c: declares a variable in the list. it gets the value, there is nothing to add it to
MultipleAssignment_Declares :: (data: *TestData) {
   for index: 1..3 {
      i := cast(s32) index;
      a := data.i[i];
      c:, a += 10, 20;          Out(data, a); Out(data, c);
      d:, a *= 3, 2;            Out(data, a); Out(data, d);
      e:, a -= ATwo(data, i);   Out(data, a); Out(data, e);
      f:, a = ATwo(data, i);    Out(data, a); Out(data, f);
      g:, a = a, f;             Out(data, a); Out(data, g);
      v:, a += AVector(data, i), 1; AShow(data, v);
      h:, a += data.i[i];       Out(data, a); Out(data, h);
      c += 1; d += 1;           Out(data, c); Out(data, d);
   }
} @gputest

// b= assigns a variable that exists in a declaration
MultipleAssignment_DeclarationAssigns :: (data: *TestData) {
   b: s32 = 70;
   c, b= := ATwo(data, data.i[1]);  Out(data, b); Out(data, c);
   d, b= := data.i[8], data.i[9];   Out(data, b); Out(data, d);
   b=, e := b + 1, b;               Out(data, b); Out(data, e);
   for 0..2 {
      b=, f := ATwo(data, b);
      Out(data, b); Out(data, f);
   }
} @gputest

MultipleAssignment_Types :: (data: *TestData) {
   a: u8 = cast(u8) (data.i[10] + 240); b: s16 = xx data.i[7]; c: u64 = xx data.i[3]; d: f64 = data.f[2]; e: s8 = xx data.n[9];
   a, b += 10, 7;                   Out(data, cast(s64) a); Out(data, cast(s64) b);
   b, c += a, a;                    Out(data, cast(s64) b); Out(data, c);
   c, d, e *= 3, 1.5, 2;            Out(data, c); OutD(data, d); Out(data, cast(s64) e);
   a, e >>= 2, 2;                   Out(data, cast(s64) a); Out(data, cast(s64) e);
   n := data.i[8] * 32; wide: s64 = data.i[15] * 5;
   x := data.i[7]; y: u8 = 201; z: s64 = -5;
   x, z <<= data.i[4] * 10, wide;   Out(data, x); Out(data, z);
   z = -5;
   y, z >>= data.i[1], wide;        Out(data, cast(s64) y); Out(data, z);
   flags: AFlags = .A; others: AFlags = .A | .B | .D;
   flags, others |= AFlags.C, AFlags.C;        Out(data, cast(u32) flags); Out(data, cast(u32) others);
   flags, others &= others, ~AFlags.A;   Out(data, cast(u32) flags); Out(data, cast(u32) others);
} @gputest

MultipleAssignment_Memory :: (data: *TestData) {
   s: AOuter;
   s.color = AVector(data, 3);
   n := data.i[1];
   s.inner[0].count, s.inner[n].weight += 4, data.f[5];
   s.inner[n].count, s.w, s.x += data.i[6], s.x, s.w;
   for s.inner { Out(data, it.count); OutF(data, it.weight); }
   AShow(data, s.color);
   { using s; x, color.y -= y, x; r, a += 1; } AShow(data, s.color);

   p := cast(*AOuter) data.memory;
   p.* = s;
   p.inner[n].count, p.color.z += 100, 0.5;
   p.xy, p.zw *= p.zw, p.xy;    AShow(data, p.color); Out(data, p.inner[1].count);
   weight := *p.inner[0].weight;
   weight.*, p.inner[1].weight -= p.inner[1].weight, weight.*;
   OutF(data, p.inner[0].weight); OutF(data, p.inner[1].weight);

   // pointers
   q := data.pairs; k := data.i[1];
   q, k += 2, 5;                OutF(data, q.b); Out(data, k);
   k, q -= 2, 1;                OutF(data, q.b); Out(data, k);

   for * aShared  it.* = xx it_index;
   aShared[1], aShared[n + 1] += 10, 20;
   for aShared  Out(data, it);
} @gputest

// (the defer has one exit. with a continue in the loop jai (0.3.003) generates a deferred a, b += x, y; twice and the cpu reads garbage)
MultipleAssignment_ControlFlow :: (data: *TestData) {
   sum, product, last := 0, 1, 0;
   for data.i {
      defer sum, last += 1, it;
      if (it & 1) product, sum += it, 2;
      else        sum, product += it, sum;
   }
   Out(data, sum); Out(data, product); Out(data, last);
} @gputest

MultipleAssignment_ValueIsTarget1 :: (data: *TestData) {
   a := data.i[1]; b := data.i[2];
   a, b += a;
   Out(data, b);
} @compileerror @"can be changed by its first targets"

MultipleAssignment_ValueIsTarget2 :: (data: *TestData) {
   v := AVector(data, 1); w := AVector(data, 2);
   w.x, v.xy, w.xy *= v.yz.x, 2, 3;
   v, w *= v;
   AShow(data, w);
} @compileerror @"can be changed by its first targets"

MultipleAssignment_ValueIsTarget3 :: (data: *TestData) {
   v := AVector(data, 1); u: f32x2;
   v.xy, u = v.yz;
   OutF(data, u.x);
} @compileerror @"can be changed by its first targets"

MultipleAssignment_ValueIsTarget4 :: (data: *TestData) {
   p := cast(*f32x4) data.memory; q := p;
   u: f32x2;
   p.xy, u += q.xy;
   OutF(data, u.x);
} @compileerror @"can be changed by its first targets"

MultipleAssignment_UserOperator :: (data: *TestData) {
   a, b: AUserType;
   a, b += 1, 2;
   Out(data, a.x);
} @compileerror @"is an operator procedure. they are not supported"

MultipleAssignment_Logical :: (data: *TestData) {
   a, b := data.yes, data.no;
   a, b &&= data.no, data.yes;
   Out(data, a);
   Out(data, b);
   a, b ||= data.yes, data.no;
   Out(data, a);
   Out(data, b);
   a, a &&= data.no, data.yes;
   Out(data, a);
   a, a ||= data.yes, data.no;
   Out(data, a);
} @gputest

// every value is evaluated, it only short circuits with one target
MultipleAssignment_LogicalDoesntShortCircuit :: (data: *TestData) {
   a, b := data.no, data.yes;
   a, b &&= MLogical(data, 1, true), MLogical(data, 2, false);
   Out(data, a);
   Out(data, b);
   a, b ||= MLogical(data, 3, true), MLogical(data, 4, false);
   Out(data, a);
   Out(data, b);
   a, b &&= MLogicalTwo(data);
   Out(data, a);
   Out(data, b);
} @gputest

MultipleAssignment_Rotate :: (data: *TestData) {
   a := data.i[1]; b := data.i[2];
   a, b <<<= 1, 2;
   Out(data, a);
   Out(data, b);
   a, b >>>= data.i[3];
   Out(data, a);
   Out(data, b);
} @gputest
