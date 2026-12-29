import { app, net } from 'electron'
import { verify } from './scenarios.mjs'
app.whenReady().then(async () => {
  await verify(net, process.env.EMOON_NET_TEST_URL)
  console.log('NET_STREAM ALL PASS')
  app.exit(0)
}).catch(error => { console.error(error); app.exit(1) })
