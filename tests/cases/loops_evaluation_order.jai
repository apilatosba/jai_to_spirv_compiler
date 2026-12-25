// loops, ranges that end at the limits of their type, evaluation order

#scope_file

NF :: (x: *s32) -> s32 { x.* += 1; return x.*; }

NG :: (a: s32, b: s32, c: s32 = 7) -> s32 { return a * 100 + b * 10 + c; }

#scope_export

LoopsEvaluationOrder_N3 :: (data: *TestData) {
   n := data.u[3];
   for < n..0 {
      Out(data, it);
      if data.count > 20 break;
   }
} @gputest

LoopsEvaluationOrder_N4 :: (data: *TestData) {
   for data.ubig - 2..data.ubig {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_N5 :: (data: *TestData) {
   for data.big - 2..data.big {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_N6 :: (data: *TestData) {
   for 0..5 {
      Out(data, it);
      it += 1;
   }
} @gputest

LoopsEvaluationOrder_N7 :: (data: *TestData) {
   for data.i {
      Out(data, it);
      it_index += 1;
      if data.count > 30 break;
   }
} @gputest

LoopsEvaluationOrder_N8 :: (data: *TestData) {
   n := data.i[5];
   for 0..n {
      n = 2;
      Out(data, it);
   }
} @gputest

LoopsEvaluationOrder_N9 :: (data: *TestData) {
   v: [] s32;
   v.data = data.ints;
   v.count = 4;
   for v {
      v.count = 2;
      Out(data, it);
   }
   for v {
      v.data = data.ints + 10;
      Out(data, it);
   }
} @gputest

LoopsEvaluationOrder_N10 :: (data: *TestData) {
   a: [4] s32;
   for * a it.* = cast(s32) it_index;
   for a {
      a[3] = 50;
      Out(data, it);
      it = 9;
   }
   for a Out(data, it);
} @gputest

LoopsEvaluationOrder_N11 :: (data: *TestData) {
   for < x, k: data.i {
      if k < 12 break;
      Out(data, x);
      Out(data, k);
   }
} @gputest

LoopsEvaluationOrder_N14 :: (data: *TestData) {
   for <=true x, k: data.i {
      Out(data, x);
      if data.count > 3 break;
   }
} @gputest

LoopsEvaluationOrder_N15 :: (data: *TestData) {
   i := 0;
   w: [3][3] s32;
   w[1][1] = 4;
   for w[i] {
      i = 1;
      Out(data, it);
   }
} @gputest

LoopsEvaluationOrder_N16 :: (data: *TestData) {
   for data.w16[5]..data.w16[7] {
      Out(data, cast(s32) it);
   }
   for data.ub8[4]..data.ub8[7] Out(data, cast(s32) it);
} @gputest

LoopsEvaluationOrder_N17 :: (data: *TestData) {
   for data.ub8[1]..data.ub8[3] {
      Out(data, cast(s32) it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_N18 :: (data: *TestData) {
   for data.l[0]..data.l[7] Out(data, it);
   for 3..1 Out(data, it);
   for < 1..3 Out(data, it);
   for < 3..1 Out(data, it);
} @gputest

LoopsEvaluationOrder_N19 :: (data: *TestData) {
   for data.u[0]..data.u[0] - 1 {
      Out(data, it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_N20 :: (data: *TestData) {
   x: s32 = 3;
   y := x + NF(*x);
   Out(data, y);
   z := NF(*x) + x;
   Out(data, z);
   w := x * NF(*x) - x;
   Out(data, w);
} @gputest

LoopsEvaluationOrder_N21 :: (data: *TestData) {
   data.i[1] = NF(*data.i[2]) + data.i[2];
   Out(data, data.i[2] + NF(*data.i[2]));
   data.i[data.i[2]] = NF(*data.i[2]);
   Out(data, data.i[4]);
   Out(data, data.i[5]);
   Out(data, data.i[6]);
} @gputest

LoopsEvaluationOrder_N22 :: (data: *TestData) {
   data.i[NF(*data.i[0])] += NF(*data.i[0]) * 10;
   for 0..5 Out(data, data.i[it]);
} @gputest

LoopsEvaluationOrder_N23 :: (data: *TestData) {
   a: [4] s32;
   k: s32 = 0;
   a[NF(*k)] += NF(*k);
   a[NF(*k)] = NF(*k) * 10;
   for a Out(data, it);
} @gputest

LoopsEvaluationOrder_N24 :: (data: *TestData) {
   k: s32 = 0;
   Out(data, NG(b = NF(*k), a = NF(*k)));
   Out(data, NG(NF(*k), c = NF(*k), b = k));
   Out(data, NG(k, NF(*k)));
} @gputest

LoopsEvaluationOrder_N25 :: (data: *TestData) {
   a, b: s32 = 1, 2;
   a, b = b, a;
   Out(data, a);
   Out(data, b);
   data.i[1], data.i[2] = data.i[2], data.i[1];
   Out(data, data.i[1]);
   k: s32 = 0;
   a, b = NF(*k), k;
   Out(data, a);
   Out(data, b);
} @gputest

LoopsEvaluationOrder_N26 :: (data: *TestData) {
   k: s32 = 0;
   s := TestPair.{ b = cast(f32) NF(*k), a = NF(*k) };
   Out(data, s.a);
   OutF(data, s.b);
   r := s32.[NF(*k), k, NF(*k)];
   for r Out(data, it);
} @gputest

LoopsEvaluationOrder_N27 :: (data: *TestData) {
   k: s32 = 1;
   b := data.yes || NF(*k) > 0;
   c := data.no && NF(*k) > 0;
   d := data.no || NF(*k) == 2;
   Out(data, k);
   Out(data, d);
   b |= NF(*k) > 0;
   Out(data, k);
} @compileerror @"operator | of bool is not supported"

LoopsEvaluationOrder_N28 :: (data: *TestData) {
   k: s32 = 2;
   k += NF(*k);
   Out(data, k);
   k = k + NF(*k);
   Out(data, k);
   v := f32x3.{1,2,3};
   v.y += v.x;
   v *= v.y;
   OutF(data, v.z);
} @gputest

LoopsEvaluationOrder_N29 :: (data: *TestData) {
   p := data.pairs;
   q := p;
   p += 1;
   q[1].a = 7;
   Out(data, p.a);
   Out(data, p - q);
   p -= 1;
   Out(data, p == q);
   r := 2 + q;
   Out(data, r.a);
} @gputest

LoopsEvaluationOrder_N30 :: (data: *TestData) {
   for i: 0..1 for j: 0..1 {
      x: s32;
      x += 1;
      y: [3] s32;
      y[i] += 1;
      Out(data, x);
      Out(data, y[0] + y[1]);
      z: s32 = ---;
      z = 4;
      Out(data, z);
   }
} @gputest

LoopsEvaluationOrder_R1 :: (data: *TestData) {
   for data.ubig - 2..data.ubig {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R2 :: (data: *TestData) {
   for data.big - 2..data.big {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R3 :: (data: *TestData) {
   for < data.u[2]..data.u[0] {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R4 :: (data: *TestData) {
   for < data.i[2]..data.i[0] {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R5 :: (data: *TestData) {
   for < data.small + 2..data.small {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R6 :: (data: *TestData) {
   for < data.u[0]..data.u[2] {
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R7 :: (data: *TestData) {
   for data.ub8[1]..data.ub8[3] {
      Out(data, cast(s32) it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R8 :: (data: *TestData) {
   x := data.b8[7];
   x += 122;
   for x..127 {
      Out(data, cast(s32) it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R9 :: (data: *TestData) {
   for data.ulbig - 2..data.ulbig {
      Out(data, it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R10 :: (data: *TestData) {
   x: s64 = S64_MAX;
   x -= data.i[1];
   for x..S64_MAX {
      Out(data, it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R11 :: (data: *TestData) {
   n := data.u[0];
   for 0..n - 1 {
      Out(data, it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R12 :: (data: *TestData) {
   n := data.u[0];
   for 1..n {
      Out(data, it);
      if data.count > 5 break;
   }
} @gputest

LoopsEvaluationOrder_R13 :: (data: *TestData) {
   for < data.ub8[5]..data.ub8[4] {
      Out(data, cast(s32) it);
      if data.count > 5 break;
   }
   for < data.ub8[4]..data.ub8[5] {
      Out(data, cast(s32) it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R14 :: (data: *TestData) {
   for data.ubig - 2..data.ubig {
      if data.i[1] == 1 {
         data.i[1] = 0;
         continue;
      }
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R15 :: (data: *TestData) {
   for data.ubig - 2..data.ubig {
      it += 1;
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R16 :: (data: *TestData) {
   for data.ubig - 5..data.ubig {
      it += 1;
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R17 :: (data: *TestData) {
   for data.u[1]..data.u[4] {
      it -= 1;
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R18 :: (data: *TestData) {
   for < data.u[4]..data.u[1] {
      it -= 3;
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest

LoopsEvaluationOrder_R19 :: (data: *TestData) {
   for < data.i[4]..data.i[1] {
      it -= 3;
      Out(data, it);
      if data.count > 10 break;
   }
} @gputest
