# Accessibility

rdap-ps should work for everyone, whether you see, hear, touch or type differently. The aim is [WCAG 2.2](https://www.w3.org/TR/WCAG22/) level AA for the [website](https://p6g9yhk6.github.io/rdap-ps/). Nobody has certified it; what's below is what the project tests itself.

## What works

- No problems found by axe-core on the website in light, dark and at phone width, with an answer on the page, and on its 404 page. That's checked on every change (`Tests/browser/site_test.mjs`) and fails the build
- Text has a contrast of at least 4.5:1 in both themes
- Everything works with the keyboard: a skip link comes first, focus is always visible, Enter runs a command, and the answer can be scrolled with the arrow keys
- When a lookup ends, a screen reader hears one line (which server answered, or what went wrong), not the whole answer, which has its own labelled region
- The website follows the system's theme or the one picked with its button, `prefers-contrast` and forced colours. Its buttons are at least 44 px high
- Animations stop when the system asks for reduced motion
- The module returns objects and normal PowerShell errors, never text that only makes sense by its colour or position

## Known limits

- The pictures of PowerShell on the website and in the README are images. Their alt text says what they show, not every value in them
- Long answers on a phone wrap in the middle of words
- `whois whois` draws a short animation when it's typed in a console, which PowerShell can't hide from a screen reader. Any key skips it, and it never plays in scripts or pipelines
- Automated checks can't tell how it sounds. It hasn't been tested by someone who relies on a screen reader, so reports are very welcome

## Reporting a problem

[Open an issue](https://github.com/P6g9YHK6/rdap-ps/issues/new/choose) and say what you were trying to do, what got in the way, and which screen reader, keyboard or setting you use. The browser or PowerShell version helps too.
