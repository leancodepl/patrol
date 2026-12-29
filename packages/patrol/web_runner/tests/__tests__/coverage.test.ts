import * as fs from "node:fs/promises"
import path from "node:path"
import { expect, test } from "@playwright/test"
import { storeCoverageAsset } from "../coverage"

test("workers share identical coverage assets and keep different contents", async ({}, testInfo) => {
  const directory = testInfo.outputPath("assets")
  await fs.mkdir(directory, { recursive: true })

  const [first, second, different, sourceMap] = await Promise.all([
    storeCoverageAsset(directory, "js", "globalThis.value = 1"),
    storeCoverageAsset(directory, "js", "globalThis.value = 1"),
    storeCoverageAsset(directory, "js", "globalThis.value = 2"),
    storeCoverageAsset(directory, "map", "{}"),
  ])

  expect(second).toBe(first)
  expect(different).not.toBe(first)
  expect((await fs.readdir(directory)).sort()).toEqual([`${first}.js`, `${different}.js`, `${sourceMap}.map`].sort())
  expect(await fs.readFile(path.join(directory, `${first}.js`), "utf8")).toBe("globalThis.value = 1")
  expect(await fs.readFile(path.join(directory, `${different}.js`), "utf8")).toBe("globalThis.value = 2")
  expect(await fs.readFile(path.join(directory, `${sourceMap}.map`), "utf8")).toBe("{}")
})
