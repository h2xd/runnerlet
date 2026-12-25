import { defineConfig, fontProviders } from 'astro/config'

const local = (name, cssVariable, weight) => ({
  provider: fontProviders.local(),
  name,
  cssVariable,
  fallbacks: ['sans-serif'],
  options: { variants: [{ weight, style: 'normal', src: [`./src/fonts/${name}.woff2`] }] },
})

export default defineConfig({
  site: 'https://h2xd.github.io',
  base: '/runnerlet',
  // The styles are small. In the page itself they are there before the first button is drawn.
  build: { inlineStylesheets: 'always' },
  devToolbar: { enabled: false },
  fonts: [local('Unbounded', '--font-title', '500 900'), local('Onest', '--font-text', '400 700')],
  // The pictures come from ../docs/images and the film from ../docs, so the page always shows those of the README.
  vite: { server: { fs: { allow: ['..'] } } },
})
