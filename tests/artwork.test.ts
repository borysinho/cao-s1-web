import assert from "node:assert/strict";
import { test } from "node:test";
import { artworkUrl, editorialEvents } from "../src/editorial-events.ts";

const demo = editorialEvents[0];

test("la portada de demostración sigue el host de la web", () => {
  const path = `/eventos-demo/${demo.image}`;
  assert.equal(artworkUrl({ id: demo.id, imageUrl: `http://localhost:18088${path}` }), path);
});

test("conserva una portada externa y descarta esquemas distintos de HTTP", () => {
  const external = `https://images.example.test/eventos-demo/${demo.image}`;
  assert.equal(artworkUrl({ id: demo.id, imageUrl: external }), external);
  assert.equal(artworkUrl({ id: demo.id, imageUrl: "data:image/png;base64,AAA" }), undefined);
});
