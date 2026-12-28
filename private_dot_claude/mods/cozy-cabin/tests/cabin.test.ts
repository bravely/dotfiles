import { expect, test } from 'claude-code/testing'

const BACKDROP = {
  plugin: 'cozy-cabin',
  component: 'Backdrop',
  requestId: 'backdrop',
  props: { scene: 'cabin', plugin: 'cozy-cabin', glass: { blur: 18, opacity: 0.72 } },
} as const

test('sets the cabin theme when the session starts', async ($, on) => {
  const scenes: unknown[] = []
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('theme.set', (_, e) => {
    scenes.push(e.backdrop)
    return { value: { isDrawn: true, requestId: 'backdrop' } }
  })

  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })

  expect(scenes).toEqual([{ scene: 'cabin', glass: { blur: 18, opacity: 0.72 } }])
})

test('draws the cabin on desktop and mobile', async $ => {
  for (const surface of ['desktop', 'mobile'] as const) {
    const ui = await $.ui.mount({ ...BACKDROP, surface })
    expect(await ui.find({ type: 'Svg' })).toBeDefined()
    await ui.unmount()
  }
})

test('the theme is silent', async ($, on) => {
  const sounds: unknown[] = []
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('theme.set', (_, e) => {
    sounds.push(e.sound)
    return { value: { isDrawn: true, requestId: 'backdrop' } }
  })

  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })

  expect(sounds).toEqual([undefined])
})
