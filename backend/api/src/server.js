import "dotenv/config";
import { createServer } from "node:http";
import { createHandler } from "./index.js";
import { closeStore } from "./store.js";

const port = Number(process.env.PORT || 3000);
const handler = createHandler();

if (!process.env.MONGODB_URI) throw new Error("Set MONGODB_URI before starting the API.");
if (!process.env.JWT_SECRET || process.env.JWT_SECRET.length < 32) {
  throw new Error("Set JWT_SECRET to a random secret of at least 32 characters.");
}

const server = createServer(async (incoming, outgoing) => {
  try {
    const headers = new Headers();
    for (const [name, value] of Object.entries(incoming.headers)) {
      if (Array.isArray(value)) value.forEach((item) => headers.append(name, item));
      else if (value !== undefined) headers.set(name, value);
    }
    const chunks = [];
    let length = 0;
    for await (const chunk of incoming) {
      length += chunk.length;
      if (length > 6_100_000) {
        outgoing.writeHead(413, { "content-type": "application/json; charset=utf-8" });
        outgoing.end(JSON.stringify({ error: "Request body is too large." }));
        return;
      }
      chunks.push(chunk);
    }
    const method = incoming.method || "GET";
    const request = new Request(new URL(incoming.url || "/", `http://${headers.get("host") || "localhost"}`), {
      method,
      headers,
      ...(method === "GET" || method === "HEAD" ? {} : { body: Buffer.concat(chunks), duplex: "half" })
    });
    const response = await handler(request);
    outgoing.writeHead(response.status, Object.fromEntries(response.headers));
    outgoing.end(Buffer.from(await response.arrayBuffer()));
  } catch (error) {
    console.error("HTTP request failed", error);
    if (!outgoing.headersSent) outgoing.writeHead(500, { "content-type": "application/json; charset=utf-8" });
    outgoing.end(JSON.stringify({ error: "Server error. Check server logs." }));
  }
});

server.listen(port, "0.0.0.0", () => {
  console.log(`Dhukaan API listening on port ${port}`);
});

server.on("error", (error) => {
  console.error(`Dhukaan API could not listen on port ${port}`, error);
  process.exitCode = 1;
});

function shutdown() {
  server.close(async () => {
    try {
      await closeStore();
      process.exit(0);
    } catch (error) {
      console.error("Could not close MongoDB connection cleanly", error);
      process.exit(1);
    }
  });
}

process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
