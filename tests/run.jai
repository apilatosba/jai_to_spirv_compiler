#!/usr/bin/env jai

//
// the differential test: every procedure of cases.jai noted @gputest is compiled to spirv, runs on the gpu, and runs on the cpu (it is a normal jai procedure).
// both have to write the same results. so jai itself says what the right answer is, not a comment and not the one who wrote the test.
// a procedure noted @imagetest uses images. the cpu doesnt have them, so it only runs on the gpu and says itself what the right answer is (see ImageTestData).
// a procedure noted @compileerror has to be rejected by the compiler, with an error that contains the other note: } @compileerror @"part of the message"
//
//    jai run.jai                         everything, on the first gpu
//    jai run.jai - device=1              on another gpu (vulkaninfo --summary lists them. lavapipe is a second opinion, it doesnt share its compiler with the hardware drivers)
//    jai run.jai - only=CaseName         one case, @gputest, @imagetest or @compileerror
//    jai run.jai - no_errors             skips the @compileerror cases (each one is its own jai process, since an error ends the compilation)
//    jai run.jai - no_run                only compiles and validates, doesnt need a gpu
//

#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Basic";
#import "String";
#import "Process";
#import "Hash_Table";
ApilaSpirv :: #import "ApilaSpirv"(METAPROGRAM = true);

BUILD_FOLDER           :: "build";
IMAGE_TEST_INVOCATIONS :: 64; // the same as in data.jai

#run {
   set_build_options_dc(.{ do_output = false });
   set_working_directory(#filepath);

   rootOptions := get_build_options();

   only:    string;
   device:  string = "0";
   errors   := true;
   run      := true;
   for rootOptions.compile_time_command_line {
      if      begins_with(it, "only=")    only = slice(it, 5, it.count - 5);
      else if begins_with(it, "device=")  device = slice(it, 7, it.count - 7);
      else if it == "no_errors"           errors = false;
      else if it == "no_run"              run = false;
      else assert(false, "unknown argument: %", it);
   }

   make_directory_if_it_does_not_exist(BUILD_FOLDER);
   if !only {
      for file_list(BUILD_FOLDER)  if (ends_with(it, ".spv")) file_delete(it);
   }

   w := compiler_create_workspace("gpu test");
   options := get_build_options(w);
   copy_commonly_propagated_fields(rootOptions, *options);
   options.output_type = .EXECUTABLE;
   options.output_executable_name = "gpu_test";
   options.output_path = BUILD_FOLDER;
   options.compile_time_command_line = .[];
   options.array_bounds_check = .ON;
   set_build_options(options, w);

   tests:      [..] *Code_Procedure_Header;
   imageTests: [..] *Code_Procedure_Header;
   errorCases: [..] *Code_Procedure_Header;
   casesAdded := false;

   compiler_begin_intercept(w);
   add_build_file("main.jai", w);
   while true {
      message := compiler_wait_for_message();
      if (message.kind != .COMPLETE) ApilaSpirv.ProcessMessage(message); // at COMPLETE it compiles the procedures with the notes of an entry point, there are none here

      if message.kind == {
         case .TYPECHECKED;
            for (cast(*Message_Typechecked) message).procedure_headers {
               for note: it.expression.notes {
                  if (note.text == "gputest")   array_add(*tests, it.expression);
                  if (note.text == "imagetest")  array_add(*imageTests, it.expression);
                  if (note.text == "compileerror")  array_add(*errorCases, it.expression);
               }
            }

         case .PHASE;
            phase := cast(*Message_Phase) message;
            if (phase.phase != .TYPECHECKED_ALL_WE_CAN || casesAdded) continue;
            casesAdded = true;

            b: String_Builder;
            append(*b, "CASES :: Case.[\n");
            Compile :: (header: *Code_Procedure_Header, workgroupSize: u32 = 1) {
               spirv, untypechecked := ApilaSpirv.CompileEntryPoint(header, .Compute, .[workgroupSize, 1, 1]);
               assert(untypechecked == null, "the body of % is not typechecked", ifx untypechecked then untypechecked.name else "");
               path := tprint("%/%.spv", BUILD_FOLDER, header.name);
               write_entire_file(path, spirv.data, spirv.count);

               result := run_command("spirv-val", path, "--relax-block-layout", "--allow-localsizeid", "--target-env", "vulkan1.4", "--scalar-block-layout");
               assert(result.type == .EXITED && result.exit_code == 0, "invalid spirv: %", path);
            }

            for tests {
               if (only && it.name != only) continue;
               Compile(it);
               print_to_builder(*b, "   .{ \"%1\", %1 },\n", it.name);
            }

            // a @compileerror case that compiles ends up here without an error, the process that started this one sees that it didnt fail
            if only {
               for errorCases  if (it.name == only) Compile(it);
            }
            append(*b, "];\n");

            append(*b, "IMAGE_CASES :: string.[\n");
            for imageTests {
               if (only && it.name != only) continue;
               Compile(it, IMAGE_TEST_INVOCATIONS);
               print_to_builder(*b, "   \"%\",\n", it.name);
            }
            append(*b, "];\n");
            add_build_string(builder_to_string(*b), w);

         case .COMPLETE;
            if ((cast(*Message_Complete) message).error_code != .NONE) exit(1);
            break;
      }
   }
   compiler_end_intercept(w);

   failed := false;
   if run {
      result := run_command(tprint("%/gpu_test", BUILD_FOLDER), device);
      if (result.type != .EXITED || result.exit_code != 0) failed = true;
   }

   if errors && !only {
      failures := 0;
      for errorCases {
         expected := "";
         for note: it.notes  if (note.text != "compileerror") expected = note.text;
         if (expected.count > 2 && expected[0] == #char "\"") expected = slice(expected, 1, expected.count - 2);

         result, output, errorOutput := run_command("jai", "run.jai", "-", tprint("only=%", it.name), "no_run", capture_and_return_output = true);
         text := tprint("%\n%", output, errorOutput);
         if result.type == .EXITED && result.exit_code == 0 {
            print("FAIL %: it has to be an error, but it compiled\n", it.name);
            failures += 1;
         } else if !expected || !contains(text, expected) {
            print("FAIL %: the error doesnt contain \"%\"\n%\n", it.name, expected, text);
            failures += 1;
         }
      }
      print("% error cases, % failed\n", errorCases.count, failures);
      if (failures) failed = true;
   }

   if (failed) exit(1);
}
