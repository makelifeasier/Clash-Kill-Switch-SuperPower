// Without JavaScript, the links still open each full-size screenshot.
const frame = document.querySelector('.shot')
const preview = frame.querySelector('img')
const choices = Array.from(document.querySelectorAll('.figure-links a'))
let selection = 0
for (const link of choices) {
  link.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.button !== 0) return
    event.preventDefault()
    const id = ++selection
    const next = new Image()
    next.onload = () => {
      if (id !== selection) return
      preview.src = next.src
      preview.alt = link.dataset.caption
      frame.href = next.src
      choices.forEach(item => item.removeAttribute('aria-current'))
      link.setAttribute('aria-current', 'true')
    }
    next.src = link.href
  })
}