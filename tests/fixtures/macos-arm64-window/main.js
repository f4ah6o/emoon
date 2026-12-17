import { app, BrowserWindow } from 'electron'
app.whenReady().then(async () => {
  const win = new BrowserWindow({title:'emoon macOS smoke',width:320,height:200,show:true})
  await win.loadFile('index.html')
  console.log('MAC_WINDOW_APP_LOADED')
  setTimeout(() => { console.log('MAC_WINDOW_APP_QUIT'); app.quit() }, 6500)
}).catch(error => { console.error(error); app.exit(1) })
