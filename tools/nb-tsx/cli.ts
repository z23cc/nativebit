import { compile, TypeFailure } from "./compiler.ts";
import type { Options } from "./compiler.ts";

const usage = "Usage: bun run tools/nb-tsx/cli.ts ENTRY -p TSCONFIG --out-dir DIR\n" +
  "       (--ir CONTRACT_IR | --contract GENERATED_TS --contract-version NAME@VERSION)\n" +
  "       [--export COMPONENT] [--contract-sha256 HEX]";

function options(args: readonly string[]): Options {
  const flags = new Map<string, string>();
  let entry: string | undefined;
  for (let i = 0; i < args.length; i++) {
    const arg = args[i]!;
    if (["-p", "--out-dir", "--ir", "--contract", "--contract-version", "--export", "--contract-sha256"].includes(arg)) {
      const value = args[++i];
      if (!value || value.startsWith("-") || flags.has(arg)) throw new Error(`invalid ${arg}\n${usage}`);
      flags.set(arg, value);
    } else if (!arg.startsWith("-") && !entry) {
      entry = arg;
    } else {
      throw new Error(`unexpected argument ${arg}\n${usage}`);
    }
  }
  const tsconfig = flags.get("-p");
  const outDir = flags.get("--out-dir");
  const ir = flags.get("--ir");
  const generated = flags.get("--contract");
  const version = flags.get("--contract-version");
  const exportName = flags.get("--export") ?? "default";
  const contract = ir && !generated && !version ? { ir } :
    !ir && generated && version && /^[^@\s]+@[^@\s]+$/.test(version) ? { generated, version } : undefined;
  if (!entry || !tsconfig || !outDir || !contract || !/^[\w$]+$/.test(exportName)) throw new Error(usage);
  const hash = flags.get("--contract-sha256");
  if (hash !== undefined && !/^[a-f0-9]{64}$/.test(hash)) throw new Error("invalid --contract-sha256");
  return { entry, tsconfig, outDir, exportName, contract, ...(hash ? { contractSha256: hash } : {}) };
}

if (process.argv.length === 3 && process.argv[2] === "--help") {
  process.stdout.write(usage + "\n");
} else {
  try {
    await compile(options(process.argv.slice(2)));
  } catch (error) {
    if (error instanceof TypeFailure) {
      process.stdout.write(error.stdout);
      process.stderr.write(error.stderr);
    }
    process.stderr.write((error instanceof Error ? error.message : String(error)) + "\n");
    process.exit(1);
  }
}
