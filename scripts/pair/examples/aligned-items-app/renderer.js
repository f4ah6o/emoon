const buttons = document.querySelectorAll('button')
let long = false

for (const button of buttons) {
  button.addEventListener('click', () => {
    long = !long
    for (const item of buttons) {
      item.firstElementChild.textContent = long ? 'Small space here' : 'Far corner'
    }
    document.getElementById('status').textContent = 'Clicked ' + button.firstElementChild.id
  })
}

document.getElementById('status').textContent = 'Ready'
