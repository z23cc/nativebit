import { mkdir, realpath } from "node:fs/promises";
import { isAbsolute, join, resolve } from "node:path";
import { fromGenerated, fromIr } from "./contract.ts";
import { bundleEntry, lower } from "./emitter.ts";
import { Diagnostic, Parser } from "./parser.ts";
import type { Template } from "./templates.ts";

export interface Options {
  entry: string;
  tsconfig: string;
  outDir: string;
  exportName: string;
  contractSha256?: string;
  contract: { ir: string } | { generated: string; version: string };
}

const entryModule = "nbtsx:entry";
const runtimeFile = join(import.meta.dir, "runtime.ts");
const decoder = new TextDecoder();

export class TypeFailure extends Error {
  constructor(readonly stdout: string, readonly stderr: string, entry: string) {
    super(new Diagnostic(entry, "", 0, 401, "bun check failed").message);
  }
}

async function typeGate(entry: string, config: string) {
  const result = Bun.spawnSync([process.execPath, "check", "--no-script", "-p", config, "--listFiles", "--strict", "true", "--exactOptionalPropertyTypes", "true", "--noCheck", "false"]);
  const stdout = decoder.decode(result.stdout);
  const stderr = decoder.decode(result.stderr);
  if (result.exitCode !== 0) {
    // The checker emits its file inventory alongside diagnostics with --listFiles.
    throw new TypeFailure(stdout.replace(/^\/[^\r\n]*\.[cm]?[jt]sx?\r?\n/gm, ""), stderr, entry);
  }
  const paths = stdout.split(/\r?\n/).filter((path) => isAbsolute(path) && /\.[cm]?[jt]sx?$/.test(path));
  const checked = new Set(await Promise.all(paths.map((path) => realpath(path).catch(() => path))));
  if (!checked.has(entry)) throw new Diagnostic(entry, "", 0, 401, "entry is outside the checked project");
  return checked;
}

export async function compile(options: Options) {
  const entry = await realpath(resolve(options.entry));
  const config = resolve(options.tsconfig);
  const checked = await typeGate(entry, config);
  const input = options.contract;
  const contractFile = resolve("ir" in input ? input.ir : input.generated);
  const contractSource = await Bun.file(contractFile).text();
  const contract = (() => {
    try {
      return "ir" in input ? fromIr(JSON.parse(contractSource)) :
        fromGenerated(contractFile, contractSource, input.version);
    } catch (error) {
      if (error instanceof Diagnostic) throw error;
      throw new Diagnostic(contractFile, contractSource, 0, 202,
        error instanceof Error ? error.message : String(error));
    }
  })();
  const templates = new Map<string, Template>();
  const failures: Diagnostic[] = [];
  let output: BunRuntime.Output;
  try {
    const built = await Bun.build({
      entrypoints: [entryModule],
      tsconfig: config,
      target: "browser",
      format: "esm",
      splitting: false,
      throw: true,
      plugins: [{
        name: "nb-tsx",
        setup(builder) {
          builder.onResolve({ filter: /^nbtsx:entry$/ }, () => ({ path: entryModule, namespace: "nbtsx" }));
          builder.onLoad({ filter: /.*/, namespace: "nbtsx" },
            () => ({ contents: bundleEntry(entry, options.exportName, options.contractSha256 ?? ""), loader: "js" }));
          builder.onResolve({ filter: /^@nativebit\/tsx$/ }, () => ({ path: runtimeFile }));
          builder.onLoad({ filter: /.*/, namespace: "file" }, async ({ path }) => {
            if (path === runtimeFile) return { contents: await Bun.file(path).text(), loader: "ts" };
            try {
              if (!checked.has(await realpath(path)) || /(?:^|\/)node_modules\//.test(path)) {
                throw new Diagnostic(path, "", 0, 301, "bundle sources must belong to the checked project");
              }
              const source = await Bun.file(path).text();
              const parser = new Parser(path, source, path.endsWith("x"));
              return { contents: lower(parser, contract, templates), loader: /\.[cm]?tsx?$/.test(path) ? "ts" : "js" };
            } catch (error) {
              if (error instanceof Diagnostic) failures.push(error);
              throw error;
            }
          });
        },
      }],
    });
    if (built.outputs.length !== 1) throw new Error("expected exactly one bundle output");
    output = built.outputs[0]!;
  } catch (error) {
    if (failures.length) throw failures.sort((a, b) => a.message.localeCompare(b.message))[0];
    throw new Diagnostic(entry, "", 0, 301, error instanceof Error ? error.message : String(error));
  }
  const manifest = JSON.stringify({
    version: 1,
    contract_version: contract.version,
    templates: [...templates.values()].sort((a, b) => a.id < b.id ? -1 : a.id > b.id ? 1 : 0),
  }, null, 2) + "\n";
  const bundle = `globalThis.__nbRowTemplatesJson = ${JSON.stringify(manifest)};\n` + await output.text();
  const out = resolve(options.outDir);
  await mkdir(out, { recursive: true });
  await Bun.write(join(out, "app.bundle.js"), bundle);
  await Bun.write(join(out, "row_templates.ir.json"), manifest);
}
