// Sample the dominant background, excluding the title bar and outer edges.
function background({width,height,data}, start, end) {
  const counts = new Map()
  for (let y=Math.floor(height*.12); y<height*.92; y+=3) {
    for (let x=Math.floor(width*start); x<width*end; x+=3) {
      const rgb = data.readUIntBE(4*(y*width+x),3)
      counts.set(rgb,(counts.get(rgb)||0)+1)
    }
  }
  const [color] = [...counts].sort((a,b)=>b[1]-a[1])[0]
  return [color>>16,(color>>8)&255,color&255]
}

export function checkTheme(reference,candidate,scheme) {
  const regions = [['sidebar',.02,.19],['main',.26,.96]].map(([name,left,right])=>{
    const expected = background(reference,left,right)
    const actual = background(candidate,left,right)
    const delta = Math.max(...actual.map((c,i)=>Math.abs(c-expected[i])))
    const ok = delta<=16 && [expected,actual].every(rgb=>rgb.every(c=>scheme==='dark'?c<128:c>=128))
    return {name,expected,actual,delta,ok}
  })
  return {scheme,regions,ok:regions.every(region=>region.ok)}
}
