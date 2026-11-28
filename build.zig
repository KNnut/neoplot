const std = @import("std");
const pack = @import("src/build/pack.zig");

pub fn build(b: *std.Build) !void {
    const strip = b.option(bool, "strip", "Remove debug information");

    const stub_wasi = b.option(bool, "stub-wasi", "Stub WASI functions") orelse true;
    const wasm_opt = b.option(bool, "wasm-opt", "Use wasm-opt (in binaryen) to make Asyncify work and optimize the Wasm binary") orelse true;

    const log = b.option(std.log.Level, "log", "Log level") orelse .err;
    const namespace = b.option(pack.PackageNamespace, "namespace", "Namespace of the Typst package") orelse .local;

    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .wasi,
        .cpu_model = .{
            .explicit = &std.Target.wasm.cpu.lime1,
        },
        .cpu_features_add = std.Target.wasm.featureSet(&.{
            .bulk_memory,
            .reference_types,
            .simd128,
            // Not supported by Asyncify
            // .tail_call,
            // Not supported by Safari
            // .multimemory,
            // Not supported by Safari
            // .relaxed_simd,
        }),
    });

    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "neoplot",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .single_threaded = true,
            .strip = strip,
            .omit_frame_pointer = strip,
            .unwind_tables = if (strip orelse false) .none else null,
        }),
    });
    exe.entry = .disabled;
    exe.rdynamic = true;
    exe.wasi_exec_model = .reactor;
    if (optimize != .debug)
        exe.lto = .full;

    const exe_options = b.addOptions();
    exe_options.addOption(std.log.Level, "log_level", log);
    exe.root_module.addOptions("build_options", exe_options);

    const ziguplot_dep = b.dependency("ziguplot", .{
        .target = target,
        .optimize = optimize,
        .@"wasm-eh" = false,
        .@"system-command" = false,
        .pipes = false,
        .history = false,
    });

    const zbor_dep = b.dependency("zbor", .{ .target = target, .optimize = optimize });
    exe.root_module.addImport("zbor", zbor_dep.module("zbor"));

    const ruby_wasm_runtime_dep = b.dependency("ruby_wasm_runtime", .{ .target = target, .optimize = optimize });
    const ruby_wasm_runtime_mod = ruby_wasm_runtime_dep.module("ruby_wasm_runtime");
    exe.root_module.addImport("ruby_wasm_runtime", ruby_wasm_runtime_mod);

    const zgp_mod = b.createModule(.{
        .root_source_file = b.path("src/gnuplot/zgp.zig"),
        .target = target,
        .optimize = optimize,
    });
    zgp_mod.addImport("ruby_wasm_runtime", ruby_wasm_runtime_mod);
    exe.root_module.addImport("zgp", zgp_mod);

    const gnuplot = @import("ziguplot").artifact(ziguplot_dep, .lib);
    gnuplot.root_module.linkLibrary(ruby_wasm_runtime_dep.artifact("ruby_wasm_runtime"));
    gnuplot.root_module.addCSourceFile(.{
        .file = b.path("src/gp_stub.c"),
        .flags = &.{"-std=c23"},
    });
    if (stub_wasi)
        gnuplot.root_module.addCSourceFile(.{
            .file = b.path("src/wasip1_stub.c"),
            .flags = &.{"-std=c23"},
        });
    exe.root_module.linkLibrary(gnuplot);

    const gnuplot_h_wf = b.addWriteFiles();
    const gnuplot_h = gnuplot_h_wf.add("gnuplot.h",
        \\#include "setshow.h"
        \\#include "fit.h"
        \\#include "gadgets.h"
        \\#include "voxelgrid.h"
        \\#include "term_api.h"
        \\#include "misc.h"
        \\#include "command.h"
        \\#include "datafile.h"
    );

    const translate_c = b.addTranslateC(.{
        .root_source_file = gnuplot_h,
        .target = target,
        .optimize = optimize,
    });
    translate_c.defineCMacro("_GNU_SOURCE", null);
    translate_c.defineCMacro("HAVE_CONFIG_H", null);

    translate_c.addIncludePath(ruby_wasm_runtime_dep.path("src"));
    for (gnuplot.root_module.include_dirs.items) |item|
        try translate_c.include_dirs.append(b.allocator, item);
    translate_c.step.dependOn(&gnuplot.step);

    const translate_c_mod = translate_c.createModule();
    zgp_mod.addImport("c", translate_c_mod);
    exe.root_module.addImport("gp_c", translate_c_mod);

    if (wasm_opt) {
        // Keep function names for Asyncify lists
        exe.root_module.strip = false;

        const run_wasm_opt = b.addSystemCommand(&.{
            "wasm-opt",
            "-n",
            "-tnh",
            "-lmu",
            "--enable-bulk-memory",
            "--enable-multivalue",
            "--enable-mutable-globals",
            "--enable-reference-types",
            "--enable-nontrapping-float-to-int",
            "--enable-sign-ext",
            "--enable-simd",
            // Not supported by Asyncify
            // "--enable-tail-call",
            "--enable-extended-const",
            // Remove DWARF to avoid warnings and the fatal error in binaryen
            "--strip-dwarf",
        });

        if (strip orelse (optimize != .debug))
            run_wasm_opt.addArgs(&.{
                "--strip-debug",
                "--strip-eh",
                "--strip-producers",
                "--strip-target-features",
            })
        else
            run_wasm_opt.addArg("-g");

        switch (optimize) {
            .debug => run_wasm_opt.addArg("-O0"), // Disable optimization in Debug mode
            .safe, .small, .fast => run_wasm_opt.addArgs(&.{
                "--gufa",
                "-Oz",
                "-Oz",
            }),
        }

        run_wasm_opt.addArgs(&.{
            "-ocimfs=0",
            "--asyncify",
        });

        switch (optimize) {
            .debug => {},
            .safe, .small => run_wasm_opt.addArgs(&.{
                "-Oz",
                "-Oz",
            }),
            .fast => run_wasm_opt.addArgs(&.{
                "-O4",
                "--flatten",
                "--rereloop",
                "-O4",
                "-Oz",
                "-Oz",
            }),
        }

        // Asyncify options
        run_wasm_opt.addArgs(&.{
            "-pa",
            "asyncify-ignore-imports",
            "-pa",
            "asyncify-ignore-indirect",
            // Indirect calls
            "-pa",
            switch (optimize) {
                .debug => "asyncify-addlist@command,set_terminal,execute_at",
                .small => "asyncify-addlist@step_through_line,set_command,evaluate_at,c.stdlib.qsort",
                .safe, .fast => "asyncify-addlist@step_through_line,set_command,evaluate_at",
            },
        });

        run_wasm_opt.addArtifactArg(exe);
        run_wasm_opt.addArgs(&.{ "-o", "-" });

        const bin_name = try std.zig.binNameAlloc(b.allocator, .{
            .root_name = exe.name,
            .cpu_arch = target.result.cpu.arch,
            .os_tag = target.result.os.tag,
            .ofmt = target.result.ofmt,
            .abi = target.result.abi,
            .output_mode = .Exe,
        });
        const install_exe = b.addInstallFileWithDir(run_wasm_opt.captureStdOut(.{}), .{
            .custom = pack.packageSubPath(b, namespace, &.{"bin"}),
        }, bin_name);
        b.getInstallStep().dependOn(&install_exe.step);
    } else {
        const install_exe = b.addInstallArtifact(exe, .{
            .dest_dir = .{ .override = .{
                .custom = pack.packageSubPath(b, namespace, &.{"bin"}),
            } },
        });
        b.getInstallStep().dependOn(&install_exe.step);
    }

    pack.installPackageToml(b, namespace);
    pack.installPackage(b, namespace);

    const pack_step = b.step("pack", "Pack the package");
    const pack_package_step = pack.packPackage(b, namespace);
    pack_step.dependOn(pack_package_step);
}
