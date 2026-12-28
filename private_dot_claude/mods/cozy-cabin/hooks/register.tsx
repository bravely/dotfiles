import type { Register, ThemeSetArgs } from 'claude-code'

import cabin from './cabin'
import colors from './colors'

const look: ThemeSetArgs = {
  colors,
  backdrop: { scene: 'cabin', glass: { blur: 18, opacity: 0.72 } },
}

const fullLook: ThemeSetArgs = {
  ...look,
  style: {
    Heading: { fontFamily: ['serif'] },
    UserMessage: { backgroundColor: 'surface-2', color: 'text-primary', radius: 18 },
  },
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    try {
      await $.theme.set(fullLook)
    } catch (error) {
      // An app too old for `style` refuses the whole set.
      $.ui.log(String(error))
      await $.theme.set(look)
    }

    return next(e)
  })

  on('ui.render', { component: 'Backdrop' }, ($, e, next) => {
    if (e.surface !== 'desktop' && e.surface !== 'mobile') {
      return next(e)
    }

    const { Svg } = $.ui.resolve(e)

    return <Svg source={cabin} alt="A cabin with lit windows in slow snow" isInteractive />
  })
}
