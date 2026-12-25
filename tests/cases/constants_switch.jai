// constants, dead code and switches on small integers

#scope_file

IA : f32 : 0.1;

IH :: #type,distinct u32;
IK : IH : 0xFFFF_FFF0;

IS :: #type,distinct s32;

IM :: (data: *TestData) -> s32 #expand { Out(data, 1); return 4; for 0..2 Out(data, 2); if data.yes Out(data, 9); return 5; }

IM2 :: (data: *TestData, c: Code) #expand { for 0..1 { #insert c; if data.no Out(data, 9); Out(data, 3); } }

IRet :: (data: *TestData, n: s32) -> s32 { for i: 0..10 { if i == n return cast(s32) (i * 2); } return -1; if n > 4 return 5; while true { Out(data, 9); } return 4; }

JE :: enum u8 { A :: 3; B :: 200; C :: 255; }

JF :: enum s8 { A :: -3; B :: 100; C :: -1; }

#scope_export

ConstantsSwitch_I1 :: (data: *TestData) {
   x: u64 = data.ulbig;
   OutF(data, cast(f32) x);
   y: f32 = cast(f32) 0xFFFF_FFFF_FFFF_FFFF;
   OutF(data, y);
} @gputest

ConstantsSwitch_I2 :: (data: *TestData) {
   y: f64 = IA;
   OutD(data, y);
   Out(data, y == 0.1);
   Out(data, y * 3 == cast(f64) data.f[1]);
} @gputest

ConstantsSwitch_I3 :: (data: *TestData) {
   a: IH = 0xFFFF_FFF0;
   b: IH = xx data.i[4];
   Out(data, a > b);
   Out(data, a / b == xx 0x3FFF_FFFC);
   Out(data, a >> 4 == xx 0xFFF_FFFF);
   Out(data, IK > 5);
   Out(data, IK / 16 == 0xFFF_FFFF);
   Out(data, cast(u32) (IK >> 4));
} @compileerror @"IH is a distinct type, literals, casts and operators of distinct types are "

ConstantsSwitch_I4 :: (data: *TestData) {
   a: IS = -7;
   b: IS = xx data.i[2];
   Out(data, cast(s32) (a / b));
   Out(data, cast(s32) (a % b));
   Out(data, a < b);
   Out(data, cast(s32) (a >> 1));
} @compileerror @"IS is a distinct type, literals, casts and operators of distinct types are "

ConstantsSwitch_I5 :: (data: *TestData) {
   #if true {
      if data.yes return;
   }
   Out(data, 1);
} @gputest

ConstantsSwitch_I6 :: (data: *TestData) {
   #if true {
      for 0..3 {
         if it == 2 break;
         Out(data, it);
      }
      return;
      for 0..3 {
         Out(data, 100 + it);
      }
   }
   if data.yes {
      Out(data, 5);
   }
   Out(data, 1);
} @gputest

ConstantsSwitch_I7 :: (data: *TestData) {
   for i: 0..2 {
      #if true {
         Out(data, i);
         break;
         if data.yes {
            Out(data, 50);
         }
         while data.yes {
            Out(data, 51);
         }
      }
      Out(data, 52);
   }
   Out(data, 53);
} @gputest

ConstantsSwitch_I8 :: (data: *TestData) {
   Out(data, IM(data));
} @gputest

ConstantsSwitch_I9 :: (data: *TestData) {
   IM2(data, #code { Out(data, 1); break; if data.yes Out(data, 2); });
   Out(data, 4);
} @gputest

ConstantsSwitch_I11 :: (data: *TestData) {
   Out(data, IRet(data, data.i[3]));
   Out(data, IRet(data, data.i[15]));
} @gputest

ConstantsSwitch_J1 :: (data: *TestData) {
   for data.b8 {
      if it == {
         case -4;
         Out(data, 1);
         case -1;
         Out(data, 2);
         case 3;
         Out(data, 3);
         case;
         Out(data, 4);
      }
   }
} @gputest

ConstantsSwitch_J2 :: (data: *TestData) {
   for data.ub8 {
      if it == {
         case 252;
         Out(data, 1);
         case 255;
         Out(data, 2);
         case 3;
         Out(data, 3);
         case;
         Out(data, 4);
      }
   }
} @gputest

ConstantsSwitch_J3 :: (data: *TestData) {
   for data.w16 {
      if it == {
         case -4;
         Out(data, 1);
         case -1;
         Out(data, 2);
         case 3;
         Out(data, 3);
         case;
         Out(data, 4);
      }
   }
} @gputest

ConstantsSwitch_J4 :: (data: *TestData) {
   for data.uw16 {
      if it == {
         case 65532;
         Out(data, 1);
         case 65535;
         Out(data, 2);
         case 3;
         Out(data, 3);
         case;
         Out(data, 4);
      }
   }
} @gputest

ConstantsSwitch_J5 :: (data: *TestData) {
   for data.l {
      if it == {
         case -4;
         Out(data, 1);
         #through;
         case -1;
         Out(data, 2);
         case 3;
         Out(data, 3);
         case;
         Out(data, 4);
      }
   }
} @gputest

ConstantsSwitch_J6 :: (data: *TestData) {
   for data.n {
      if it == {
         case -4;
         Out(data, 1);
         case -1;
         Out(data, 2);
         continue;
         case -3;
         break;
      }
      Out(data, it);
   }
} @gputest

ConstantsSwitch_J7 :: (data: *TestData) {
   if data.ulbig == {
      case 0xFFFF_FFFF_FFFF_FFFF;
      Out(data, 1);
      case;
      Out(data, 2);
   }
   if data.f[2] == {
      case 1;
      Out(data, 1);
      case 2;
      Out(data, 2);
   }
   if data.yes == {
      case true;
      Out(data, 1);
      case false;
      Out(data, 0);
   }
} @gputest

ConstantsSwitch_J8 :: (data: *TestData) {
   e := cast(JE) data.ub8[3];
   if e == {
      case .A;
      Out(data, 1);
      case .B;
      Out(data, 2);
      case .C;
      Out(data, 3);
   }
   Out(data, cast(s32) e);
   Out(data, e == .C);
   Out(data, e > .A);
} @gputest

ConstantsSwitch_J9 :: (data: *TestData) {
   e := cast(JF) data.b8[3];
   if #complete e == {
      case .A;
      Out(data, 1);
      case .B;
      Out(data, 2);
      case .C;
      Out(data, 3);
   }
   Out(data, cast(s32) e);
   Out(data, e == .C);
   Out(data, e < .A);
   Out(data, e < .B);
} @gputest
