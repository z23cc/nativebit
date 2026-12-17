import { mkdir, realpath } from "node:fs/promises";
import { dirname, isAbsolute, join, relative, resolve } from "node:path";
import { fromGenerated, fromIr } from "./contract.ts";
import { bundleEntry, lower } from "./emitter.ts";
import { Diagnostic, Parser } from "./parser.ts";
import type { Tables } from "./emitter.ts";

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

const tsSource = /\.(?:ts|tsx|mts|cts)$/;
const scheme = /^[a-z][a-z0-9+.-]*:/i;

async function typeGate(entry: string, config: string) {
  const result = Bun.spawnSync([
    // Without `--no-pretty`, Bun switches to XML diagnostics when it detects a coding agent.
    process.execPath, "check", "--no-script", "--no-pretty", "-p", config, "--listFiles",
    "--strict", "true", "--exactOptionalPropertyTypes", "true", "--noCheck", "false",
    "--lib", "es2023", "--allowJs", "false", "--checkJs", "false",
  ]);
  const stdout = decoder.decode(result.stdout);
  const stderr = decoder.decode(result.stderr);
  const lines = stdout.split(/(?<=\n)/);
  const inventory = lines.map((line) => line.trimEnd()).filter((path) =>
    isAbsolute(path) && /\.[cm]?[jt]sx?$/.test(path));
  const checked = new Set(await Promise.all(inventory.map((path) => realpath(path).catch(() => path))));
  // Scan the original files even if an unused suppression made the checker fail.
  for (const path of new Set([entry, ...checked])) {
    if (!tsSource.test(path)) throw new Diagnostic(path, "", 0, 301, "only checked TypeScript sources are supported");
    const source = await Bun.file(path).text();
    let parser: Parser;
    try {
      parser = new Parser(path, source, path.endsWith(".tsx"));
    } catch (error) {
      if (result.exitCode === 0) throw error;
      continue;
    }
    if (result.exitCode === 0 && /\.d\.[cm]?ts$/.test(path)) parser.auditTypeSyntax();
    for (const comment of parser.comments) {
      const suppression = /@ts-(ignore|expect-error|nocheck)\b/i.exec(comment.text);
      if (suppression) parser.fail(comment.start + suppression.index, 301, "TypeScript suppression directives are forbidden");
    }
  }
  if (result.exitCode !== 0) {
    const diagnostics = lines.filter((line) => {
      const path = line.trimEnd();
      return !path.startsWith("bundled:///libs/") && !inventory.includes(path);
    }).join("");
    throw new TypeFailure(diagnostics, stderr, entry);
  }
  if (lines.some((line) => /^bundled:\/\/\/libs\/lib\.(?:dom|webworker|scripthost)/.test(line))) {
    throw new Diagnostic(entry, "", 0, 301, "browser and worker type libraries are forbidden");
  }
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
  const tables: Tables = { templates: new Map(), keymaps: new Map() };
  const failures: Diagnostic[] = [];
  const projectRoot = await realpath(dirname(config));
  const srcPaths = new Map<string, string>();
  const toVirtualSrc = async (filePath: string) => {
    const abs = await realpath(filePath);
    const rel = relative(projectRoot, abs).replaceAll("\\", "/");
    srcPaths.set(rel, abs);
    return { path: rel, namespace: "nbtsx-src" };
  };
  let output: BunRuntime.Output;
  try {
    const built = await Bun.build({
      entrypoints: [entryModule],
      root: projectRoot,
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
            () => ({ contents: bundleEntry(entry, options.exportName, options.contractSha256 ?? ""), loader: "js", resolveDir: projectRoot }));
          builder.onResolve({ filter: /^@nativebit\/tsx$/ }, () => ({ path: "runtime.ts", namespace: "nbtsx-runtime" }));
          builder.onLoad({ filter: /.*/, namespace: "nbtsx-runtime" },
            async () => ({ contents: await Bun.file(runtimeFile).text(), loader: "ts" }));
          builder.onResolve({ filter: scheme }, ({ path, importer }) => {
            const error = new Diagnostic(srcPaths.get(importer) ?? (importer || entry), "", 0, 301,
              `non-file module specifier is forbidden: ${path}`);
            failures.push(error);
            throw error;
          });
          const resolveProject = async ({ path, importer, resolveDir }: { path: string; importer: string; resolveDir: string }) => {
            if (path === entryModule || path === "@nativebit/tsx" || scheme.test(path)) return undefined;
            const importerAbs = srcPaths.get(importer);
            const baseDir = importerAbs ? dirname(importerAbs) : (resolveDir || projectRoot);
            const candidate = isAbsolute(path) ? path : resolve(baseDir, path);
            for (const target of [candidate, `${candidate}.tsx`, `${candidate}.ts`]) {
              try {
                const abs = await realpath(target);
                if (tsSource.test(abs) && checked.has(abs) && !/(?:^|\/)node_modules\//.test(abs)) {
                  return await toVirtualSrc(abs);
                }
              } catch { /* try next extension */ }
            }
            return undefined;
          };
          builder.onResolve({ filter: /.*/, namespace: "file" }, resolveProject);
          builder.onResolve({ filter: /.*/, namespace: "nbtsx" }, resolveProject);
          builder.onResolve({ filter: /.*/, namespace: "nbtsx-src" }, resolveProject);
          builder.onLoad({ filter: /.*/, namespace: "nbtsx-src" }, async ({ path }) => {
            const abs = srcPaths.get(path);
            if (!abs) throw new Diagnostic(path, "", 0, 301, "bundle sources must belong to the checked project");
            try {
              const source = await Bun.file(abs).text();
              const parser = new Parser(abs, source, abs.endsWith(".tsx"));
              return { contents: lower(parser, contract, tables), loader: "ts", resolveDir: dirname(abs) };
            } catch (error) {
              if (error instanceof Diagnostic) failures.push(error);
              throw error;
            }
          });
          builder.onLoad({ filter: /.*/, namespace: "file" }, async ({ path }) => {
            try {
              if (!tsSource.test(path) || !checked.has(await realpath(path)) || /(?:^|\/)node_modules\//.test(path)) {
                throw new Diagnostic(path, "", 0, 301, "bundle sources must belong to the checked project");
              }
              const source = await Bun.file(path).text();
              const parser = new Parser(path, source, path.endsWith(".tsx"));
              return { contents: lower(parser, contract, tables), loader: "ts" };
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
  const byId = <T extends { id: string }>(items: Iterable<T>) =>
    [...items].sort((a, b) => a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  const keymaps = byId(tables.keymaps.values());
  const manifest = JSON.stringify({
    version: 1,
    contract_version: contract.version,
    templates: byId(tables.templates.values()),
    ...(keymaps.length ? { keymaps } : {}),
  }, null, 2) + "\n";
  const bundle = `globalThis.__nbRowTemplatesJson = ${JSON.stringify(manifest)};\n` + await output.text();
  const out = resolve(options.outDir);
  await mkdir(out, { recursive: true });
  await Bun.write(join(out, "app.bundle.js"), bundle);
  await Bun.write(join(out, "row_templates.ir.json"), manifest);
}
