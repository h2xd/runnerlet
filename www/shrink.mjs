// Makes the drawings of Gallery small, for scripts/pictures.sh:
//
//   node www/shrink.mjs <folder with PNG files> <folder>   as WebP, for the README and the website
//   node www/shrink.mjs <file.png or file.icns> …          the same files with 256 colors, for the icons
import { readdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import sharp from 'sharp'

const paint = png => sharp(png).png({ palette: true, quality: 100, effort: 10 }).toBuffer()

async function toWebP(from, to) {
  const names = (await readdir(from)).filter(name => name.endsWith('.png'))
  await Promise.all(names.map(name =>
    // This also turns the colors of the screen into those of the web. The width is twice that of a README.
    sharp(join(from, name)).resize({ width: 1690, withoutEnlargement: true })
      .webp({ quality: 86, effort: 6, smartSubsample: true })
      .toFile(join(to, name.replace(/png$/, 'webp')))))
}

/** An .icns file is a list of pictures. Each has four letters, its length with these eight bytes, and its data. */
async function paintIcon(icon) {
  const parts = []
  for (let at = 8; at < icon.length; at += icon.readUInt32BE(at + 4)) {
    const part = icon.subarray(at, at + icon.readUInt32BE(at + 4)), data = part.subarray(8)
    const small = data.toString('latin1', 1, 4) === 'PNG' ? await paint(data) : data
    parts.push(head(part.toString('latin1', 0, 4), small.length), small)
  }
  const all = Buffer.concat(parts)
  return Buffer.concat([head('icns', all.length), all])
}

function head(letters, length) {
  const bytes = Buffer.alloc(8)
  bytes.write(letters, 'latin1')
  bytes.writeUInt32BE(length + 8, 4)
  return bytes
}

const paths = process.argv.slice(2)
if (/\.(png|icns)$/.test(paths[0])) {
  for (const path of paths) {
    const file = await readFile(path)
    await writeFile(path, await (path.endsWith('.icns') ? paintIcon(file) : paint(file)))
  }
} else {
  await toWebP(...paths)
}
