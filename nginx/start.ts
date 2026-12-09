import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { loadPorts } from "./ports.ts";

const ports = loadPorts();
const project = fileURLToPath(new URL("..", import.meta.url));
const local = resolve(
  process.env.ENTRADASYA_LOCAL_DIR ?? join(project, ".local"),
);
const prefix = join(local, "nginx");
const build = resolve(process.env.WEB_DIST ?? join(project, "dist"));
const bundled = join(project, ".local/tools/nginx/usr/bin/nginx");
const command =
  process.env.NGINX_BIN ?? (existsSync(bundled) ? bundled : "nginx");

if (/["\\$\r\n]/.test(build)) {
  throw new Error("La ruta de Nginx contiene caracteres no admitidos.");
}

const variables: Record<string, string> = {
  ...ports,
  WEB_HOST: "127.0.0.1",
  AUTH_HOST: "127.0.0.1",
  EVENTS_HOST: "127.0.0.1",
  ORDERS_HOST: "127.0.0.1",
  TICKETS_HOST: "127.0.0.1",
  CHECKIN_HOST: "127.0.0.1",
  WEB_DIST: build,
};
const template = await readFile(new URL("./nginx.conf.template", import.meta.url), "utf8");
export const options = template.replace(/\$\{([A-Z_]+)\}/g, (_placeholder, name: string) => {
  if (!Object.hasOwn(variables, name)) {
    throw new Error(`Variable de Nginx desconocida: ${name}.`);
  }
  return variables[name];
});

await mkdir(prefix, { recursive: true, mode: 0o700 });
const config = join(prefix, "nginx.conf");
await writeFile(config, options, { mode: 0o600 });
const args = ["-e", "stderr", "-p", prefix + "/", "-c", config];
if (process.argv.includes("--check")) args.push("-t");
const bundledLibs = join(project, ".local/tools/nginx/usr/lib64");
const env =
  command === bundled
    ? {
        ...process.env,
        LD_LIBRARY_PATH: [bundledLibs, process.env.LD_LIBRARY_PATH]
          .filter(Boolean)
          .join(":"),
      }
    : process.env;
const child = spawn(command, args, { stdio: "inherit", env });
for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => {
    child.kill("SIGTERM");
  });
}
child.once("error", (error) => {
  console.error(error.message);
  process.exitCode = 1;
});
child.once("exit", (code, signal) => {
  process.exitCode = code ?? (signal === "SIGTERM" ? 0 : 1);
});
