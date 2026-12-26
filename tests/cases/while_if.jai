// while and if conditions, named loops

#scope_file

DE :: enum_flags u32 { A; B; C; }

IK :: 5;
IK0 : u32 : 0;
IKF :: 1.5;
IP :: struct { a := 7; b: s32; k: bool; e: [2] s32; v: f32x3 = .{1, 2, 3}; }
IPP :: struct { p: *TestPair; n := 4; }
IE :: enum { X :: 3; Y; }
IOdd :: (n: s32, data: *TestData) -> bool { Out(data, 100 + n); return cast(bool) (n & 1); }
IO :: (n: s32) -> bool { return cast(bool) (n & 1); }
IO64 :: (n: s64) -> bool { return cast(bool) (n & 1); }
ITen :: (n: s32, data: *TestData) -> s32 { Out(data, 200 + n); return n * 10; }
IN :: (n: s32) -> s32 { return n * 10; }
INot :: (b: bool) -> bool { return !b; }
ITrue :: () -> bool { return true; }
IThree :: () -> s32 { return 3; }
IDef :: (a: s32 = 4) -> bool { return a == 4; }
ITwo :: (a: s32, b: s32) -> bool { return a < b; }
IInc :: (a: s32, p: *s32) -> bool { p.* += 100; return a > 0; }
IMac :: (a: s32) -> bool #expand { return a == 5; }
IMacInc :: (a: s32, p: *s32) -> bool #expand { p.* += 100; return true; }
IStruct :: (p: IP) -> bool { return p.a == 7; }
IGive :: (data: *TestData) -> IP { Out(data, 300); return IP.{b = 2}; }
INop :: (data: *TestData, x: s32) { Out(data, x); }

#scope_export

WhileIf_D7 :: (data: *TestData) {
   p := data.ints;
   while p {
      Out(data, p.*);
      p += 1;
      if p.* > 103 p = null;
   }
} @gputest

WhileIf_D8 :: (data: *TestData) {
   x := 3.0;
   while x {
      OutF(data, x);
      x -= 1;
   }
} @gputest

WhileIf_D9 :: (data: *TestData) {
   v: [] s32;
   v.data = data.ints;
   v.count = 2;
   if v Out(data, 1);
   v.count = 0;
   if v Out(data, 2);
   if !v Out(data, 3);
} @compileerror @"cant cast [] s32 to bool"

WhileIf_D10 :: (data: *TestData) {
   v: [] s32;
   v.data = data.ints;
   v.count = 2;
   while v {
      Out(data, v[0]);
      v.data += 1;
      v.count -= 1;
   }
} @compileerror @"a [] s32 cant be converted to a bool"

WhileIf_D11 :: (data: *TestData) {
   while a := data.i[3] > 0 {
      while b := data.i[4] > 0 {
         data.i[4] -= 1;
         if data.i[4] == 2 continue b;
         if data.i[4] == 1 break a;
         Out(data, data.i[4]);
      }
      data.i[3] -= 1;
   }
   Out(data, data.i[3]);
} @gputest

WhileIf_D12 :: (data: *TestData) {
   for i: 0..3 {
      for j: 0..3 {
         if j == 2 continue i;
         if i == 2 break i;
         Out(data, i * 10 + j);
      }
   }
} @gputest

WhileIf_D13 :: (data: *TestData) {
   for i: 0..3 {
      while c := data.i[5] > 0 {
         data.i[5] -= 1;
         defer Out(data, 7);
         if data.i[5] == 3 continue i;
         Out(data, data.i[5]);
      }
   }
} @gputest

WhileIf_D14 :: (data: *TestData) {
   f := cast(DE) data.i[3];
   if f & .A Out(data, 1);
   if f & .C Out(data, 2);
   while f & .B {
      f &= ~.B;
      Out(data, 3);
   }
   x := ifx f & .A then 5 else 6;
   Out(data, x);
   Out(data, ifx f & .C 1 else 0);
} @gputest

WhileIf_D15 :: (data: *TestData) {
   while true {
      data.i[0] += 1;
      if data.i[0] == 3 continue;
      if data.i[0] > 5 break;
      Out(data, data.i[0]);
   }
} @gputest

WhileIf_D16 :: (data: *TestData) {
   a: [4] s32;
   if a Out(data, 1);
   if data.i Out(data, 2);
   s := data.pairs[2];
} @compileerror @"cant cast [4] s32 to bool"

// ifx without else: the default value of the type

WhileIf_IfxNoElse :: (data: *TestData) {
   Out(data, ifx data.yes then data.i[3]);
   Out(data, ifx data.no then data.i[3]);
   OutF(data, ifx data.no then data.f[3]);
   OutF(data, ifx data.yes then data.f[3]);
   Out(data, ifx data.no then data.yes);
   Out(data, ifx data.yes then data.yes);
   Out(data, ifx data.no then ITen(1, data));
   Out(data, ifx data.yes then ITen(2, data));
   x: s32 = 5;
   x += ifx data.i[1] then data.i[3];
   x += ifx data.i[0] then data.i[9];
   Out(data, x);
   e := ifx data.no then IE.Y;
   Out(data, cast(s64) e);
   Out(data, ifx data.no then data.l[2]);
   Out(data, cast(s32) (ifx data.no then data.ub8[1]));
} @gputest

WhileIf_IfxNoElseStructs :: (data: *TestData) {
   a := ifx data.no then IGive(data);
   Out(data, a.a); Out(data, a.b); Out(data, a.k); OutF(data, a.v.z);
   b := ifx data.yes then IGive(data);
   Out(data, b.a); Out(data, b.b);
   v := ifx data.no then f32x3.{4, 5, 6};
   OutF(data, v.x + v.y);
   e: [3] s32; e[1] = 6;
   e2 := ifx data.no then e;
   Out(data, e2[1]);
   e2 = ifx data.yes then e;
   Out(data, e2[1]);
   p := ifx data.no then data.pairs;
   Out(data, p == null);
   p = ifx data.yes then data.pairs + 2;
   Out(data, p.a);
   q := ifx data.no then IPP.{ p = data.pairs };
   Out(data, q.p == null); Out(data, q.n);
} @gputest

WhileIf_IfxNoValue :: (data: *TestData) {
   ifx data.yes then INop(data, 1);
   ifx data.no then INop(data, 2);
   ifx data.no then INop(data, 3) else INop(data, 4);
   ifx data.yes then ITen(5, data);
} @gputest

// ifx without then: the interesting part of the condition, see GetImplicitThen

WhileIf_IfxNoThen :: (data: *TestData) {
   n := data.i[5]; m := data.i[8]; z := data.i[0]; t := data.yes; f := data.no;
   Out(data, ifx n else m);          Out(data, ifx z else m);
   Out(data, ifx !z else m);         Out(data, ifx !n else m);
   Out(data, ifx n > 2 else m);      Out(data, ifx n > 7 else m);    Out(data, ifx 2 < n else m);
   Out(data, ifx n + 1 > 2 else m);  Out(data, ifx n + 1 else m);    Out(data, ifx n - 5 else m);
   Out(data, ifx n & 4 else m);      Out(data, ifx n & 2 else m);
   Out(data, ifx f || t else f);     Out(data, ifx t && n > 2 else f);
   Out(data, ifx n && m else f);     Out(data, ifx (n > 7) || t else f);
   Out(data, ifx !(f || f) else t);  Out(data, ifx !(n && z) else t);
   Out(data, ifx !!n else m);        Out(data, ifx !(n > 7) else m);
   Out(data, ifx cast(bool) n else t);
   Out(data, ifx cast(s64) n else 9);
   Out(data, ifx cast(s64) n > 3 else 9);
   Out(data, ifx (ifx t then n) else m);
   Out(data, ifx (ifx n > 2) else m);
   Out(data, ifx -n else m);         Out(data, ifx ~n else m);
} @gputest

// only one comparison is looked through
WhileIf_IfxNoThenNested :: (data: *TestData) {
   n := data.i[5]; m := data.i[8]; z := data.i[0]; t := data.yes; f := data.no;
   Out(data, ifx (n > 7) == f else t);
   Out(data, ifx (n > 7) != t else t);
   Out(data, ifx (f && t) == f else t);
   Out(data, ifx ((n > 2) == t) == t else f);
   Out(data, ifx !((n > 7) == f) else t);
   Out(data, ifx (!n) == f else m);
   Out(data, ifx IO(n) == t else m);
   Out(data, ifx !IO(n) == f else m);
   Out(data, ifx INot(!n) else m);
   Out(data, ifx INot(n > 7) else m);
   Out(data, ifx INot(n > 7) == t else t);
   Out(data, ifx INot(INot(n > 2)) else m);
   Out(data, ifx INot((n > 7) == t) else t);
   Out(data, ifx INot(n || n) else t);
   Out(data, ifx !(!(n > 2)) else m);
   Out(data, ifx !!!z else m);
} @gputest

WhileIf_IfxNoThenNoElse :: (data: *TestData) {
   n := data.i[5]; z := data.i[0];
   Out(data, ifx n);  Out(data, ifx z);  Out(data, ifx n > 9);  Out(data, ifx n > 2);
   Out(data, ifx IO(n));  Out(data, ifx IO(n + 1));
   Out(data, cast(s32) (ifx data.ub8[1] > data.l[2]));
   OutF(data, ifx data.f[5] > 1);  OutF(data, ifx data.f[1] > 1);
} @gputest

// the value of a call is not what it returns but its first argument
WhileIf_IfxNoThenCalls :: (data: *TestData) {
   n := data.i[5]; m := data.i[8];
   Out(data, ifx IOdd(n, data));
   Out(data, ifx IOdd(m, data) else ITen(n, data));
   Out(data, ifx ITen(ITen(n, data), data) else m);
   Out(data, ifx IO(ITen(n, data) + 1) else m);
   Out(data, ifx IO(n) else m);
   Out(data, ifx IO(m) else 1);
   Out(data, ifx IN(n) else m);
   Out(data, ifx IN(n) > 3 else m);
   Out(data, ifx IO(IN(n)) else m);
   Out(data, ifx IO(IN(n) + 1) else m);
   Out(data, ifx IO(n * 3) else m);
   Out(data, cast(s32) (ifx IO64(data.ub8[7]) else data.ub8[6]));
   Out(data, ifx ITrue() else data.no);
   Out(data, ifx IThree() else m);
   Out(data, ifx IThree() > 2 else m);
   Out(data, ifx IDef() else data.no);
   Out(data, ifx ITwo(n, m) else 1);
   Out(data, ifx ITwo(b = m, a = n) else 1);
   Out(data, ifx ITwo(IThree(), n) else 1);
   Out(data, ifx IMac(n) else m);
   Out(data, ifx IStruct(IP.{b = 5}) then 1 else 2);
   s := IP.{ b = 6 };
   Out(data, (ifx IStruct(s)).b);
} @gputest

// everything is evaluated once, and the value is the one before the condition was evaluated
WhileIf_IfxNoThenEvaluation :: (data: *TestData) {
   Out(data, ifx ITen(1, data) + 1 else 5);
   Out(data, ifx data.ints[ITen(0, data)] else 5);
   Out(data, ifx data.i[ITen(0, data)] == 0 else 5);
   Out(data, ifx IO(data.i[ITen(0, data) + 3]) else ITen(4, data));
   Out(data, ifx data.i[0] else ITen(5, data));
   Out(data, ifx data.i[1] else ITen(6, data));
   Out(data, ifx IInc(data.ints[1], data.ints + 1) else 5);
   Out(data, data.ints[1]);
   Out(data, ifx IMacInc(data.ints[2], data.ints + 2) else 5);
   Out(data, data.ints[2]);
   for 0..3  Out(data, ifx it > 1 else 50);
} @gputest

WhileIf_IfxNoThenTypes :: (data: *TestData) {
   OutF(data, ifx data.f[0] else 3.5);
   OutF(data, ifx data.f[3] else 3.5);
   OutF(data, ifx data.f[3] - 1.5 else 1.0);
   e := IE.Y;
   Out(data, cast(s64) (ifx e == .Y else .X));
   Out(data, cast(s64) (ifx e == .X));
   p: *TestPair;
   Out(data, (ifx p else data.pairs + 1).a);
   p = data.pairs + 2;
   Out(data, (ifx p else data.pairs + 1).a);
   Out(data, (ifx p != null else data.pairs + 1).a);
   s: IP; s.b = 4; s.k = true;
   Out(data, ifx s.k else data.no);
   Out(data, ifx s.b else 9);
   Out(data, ifx s.e[1] else 9);
} @gputest

WhileIf_IfxNoThenNamedCall :: (data: *TestData) {
   Out(data, ifx ITwo(b = ITen(data.i[8], data), a = ITen(data.i[5], data)) else 1);
} @compileerror @"ifx without then is not supported if its condition has named arguments with a call in them"

WhileIf_IfxBlock :: (data: *TestData) {
   x := ifx data.yes { Out(data, 1); data.i[3]; } else { data.i[4]; }
   Out(data, x);
} @compileerror @"the then of an ifx can only be one expression"

WhileIf_NotOfConstant :: (data: *TestData) {
   if !IK   Out(data, 1); else Out(data, 2);
   if !IK0  Out(data, 3); else Out(data, 4);
   if !IKF  Out(data, 5); else Out(data, 6);
   Out(data, !(cast(s32) 7) || data.no);
   Out(data, ifx !(cast(s32) 5) else data.i[2]);
   Out(data, ifx !IK0 then data.i[1] else data.i[2]);
} @gputest
