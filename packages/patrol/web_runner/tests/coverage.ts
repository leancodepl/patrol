import { createHash, randomUUID } from "node:crypto"
import * as fs from "node:fs/promises"
import * as path from "path"
import { Page, TestInfo } from "@playwright/test"
import { logger } from "./logger"

// Set by patrol_cli for `patrol test --coverage` on web. When present, raw V8
// coverage is written here as one JSON file per test. Newer CLIs opt in to
// keeping script and source-map contents separate from the execution ranges.
const coverageDir = process.env.PATROL_WEB_COVERAGE_DIR
const shareAssets = process.env.PATROL_WEB_COVERAGE_SHARED_ASSETS === "true"

export async function startCoverage(page: Page): Promise<void> {
  if (!coverageDir) {
    return
  }

  try {
    // resetOnNavigation: false keeps initial-load coverage across navigation.
    await page.coverage.startJSCoverage({ resetOnNavigation: false })
  } catch (error) {
    logger.error(`Failed to start JS coverage collection: ${error}`)
  }
}

export async function stopAndSaveCoverage(page: Page, testInfo: TestInfo): Promise<void> {
  if (!coverageDir) {
    return
  }

  try {
    const entries = await page.coverage.stopJSCoverage()
    const assetsDir = shareAssets ? path.join(coverageDir, "assets") : undefined
    await fs.mkdir(assetsDir ?? coverageDir, { recursive: true })

    const scripts: CoverageScriptEntry[] = (
      await Promise.all(
        entries.map(async ({ url, scriptId, source, functions }) => {
          if (!url || !source) {
            return null
          }

          const sourceMap = await fetchSourceMap(page, url, source)
          if (!sourceMap) {
            return null
          }
          if (!assetsDir) {
            return { url, scriptId, source, sourceMap, functions }
          }
          const [sourceHash, sourceMapHash] = await Promise.all([
            storeCoverageAsset(assetsDir, "js", source),
            storeCoverageAsset(assetsDir, "map", sourceMap),
          ])
          return { url, scriptId, sourceHash, sourceMapHash, functions }
        }),
      )
    ).filter(s => !!s)

    if (scripts.length === 0) {
      logger.warn(`No source-mapped scripts in JS coverage for test "${testInfo.title}"`)
      return
    }

    // testId is stable across retries, so a retry overwrites the failed
    // attempt instead of double-counting.
    await fs.writeFile(path.join(coverageDir, `${testInfo.testId}.json`), JSON.stringify({ entries: scripts }))
  } catch (error) {
    logger.error(`Failed to collect JS coverage: ${error}`)
  }
}

type CoverageScriptEntry = {
  url: string
  scriptId: string
  functions: unknown
} & ({ source: string; sourceMap: string } | { sourceHash: string; sourceMapHash: string })

export async function storeCoverageAsset(directory: string, extension: "js" | "map", content: string): Promise<string> {
  const hash = createHash("sha256").update(content).digest("hex")
  const target = path.join(directory, `${hash}.${extension}`)
  try {
    await fs.access(target)
    return hash
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
      throw error
    }
  }

  // Workers can discover the same asset concurrently. Publish the complete
  // file atomically so an interrupted worker cannot leave a truncated asset.
  const temporary = `${target}.${randomUUID()}.tmp`
  try {
    await fs.writeFile(temporary, content)
    await fs.rename(temporary, target)
  } catch (error) {
    await fs.rm(temporary, { force: true })
    throw error
  }
  return hash
}

async function fetchSourceMap(page: Page, scriptUrl: string, source: string): Promise<string | null> {
  // The last sourceMappingURL comment wins, matching browser behavior. Anchored
  // to the line so a `sourceMappingURL=` inside a string literal can't false-match.
  const matches = [...source.matchAll(/^[ \t]*\/\/[#@][ \t]*sourceMappingURL=(\S+)[ \t]*$/gm)]
  const mapUrl = matches.at(-1)?.[1]
  if (!mapUrl) {
    return null
  }

  try {
    if (mapUrl.startsWith("data:")) {
      const response = await fetch(mapUrl)
      return response.ok ? await response.text() : null
    }

    const response = await page.request.get(new URL(mapUrl, scriptUrl).toString())
    return response.ok() ? await response.text() : null
  } catch {
    return null
  }
}
