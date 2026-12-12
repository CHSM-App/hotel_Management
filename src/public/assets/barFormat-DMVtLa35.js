import{tt as e}from"./index-CGeFe_cD.js";import{n as t}from"./api-7PwZYcsY.js";var n=()=>e()?.token,r=(e,n=`Something went wrong. Try again.`)=>e instanceof t?e.message:n,i=e=>Number(e||0).toLocaleString(`en-IN`);function a(e){let t=e.bottles;return`${i(e.stockMl)} ml (${i(t)} bottle${Math.abs(t)===1?``:`s`} + ${i(e.looseMl)} ml)`}var o=e=>`${i(e.stockMl)} ml (${i(e.bottles)} btl + ${i(e.looseMl)} ml)`,s=()=>new Date(Date.now()+198e5).toISOString().slice(0,10),c=()=>`${s().slice(0,8)}01`,l=e=>String(e??``).replace(/[&<>"]/g,e=>({"&":`&amp;`,"<":`&lt;`,">":`&gt;`,'"':`&quot;`})[e]),u=()=>80;function d({lodgeName:e,title:t=`KOT`,where:n,orderNo:r,guest:i,note:a,time:o,items:s}){let c=u(),d=new Date(o||Date.now()),f=d.toLocaleDateString(`en-IN`,{day:`2-digit`,month:`short`,year:`numeric`}),p=d.toLocaleTimeString(`en-IN`,{hour:`2-digit`,minute:`2-digit`,hour12:!0}),m=s.reduce((e,t)=>e+t.qty,0),h=s.map((e,t)=>`<tr><td class="q">${e.qty}</td><td class="x">&times;</td><td class="n">${l(e.name)}</td></tr>${t<s.length-1?`<tr class="sep"><td colspan="3"></td></tr>`:``}`).join(``),g=window.open(``,`_blank`,`width=380,height=640`);return g?(g.document.write(`<html><head><title>${l(t)}</title>
    <style>
      @page{size:${c}mm auto;margin:0}
      *{box-sizing:border-box}
      body{font:${c===58?12:13}px 'Courier New',monospace;margin:0;padding:3mm 2mm;width:${c-2}mm;color:#000}
      .c{text-align:center}.lodge{font-size:1.15em;font-weight:bold;letter-spacing:.5px;text-transform:uppercase}
      .title{display:block;margin:6px 0 2px;padding:3px 0;border:2px solid #000;font-weight:bold;font-size:1.2em;letter-spacing:2px;text-align:center}
      .where{font-size:1.9em;font-weight:bold;text-align:center;margin:8px 0 4px;line-height:1.1}
      .meta{display:flex;justify-content:space-between;margin:2px 0}
      hr{border:0;border-top:2px solid #000;margin:6px 0}hr.d{border-top:1px dashed #000}
      table{width:100%;border-collapse:collapse}
      td{vertical-align:top;padding:3px 0}
      .q{width:22%;font-size:1.5em;font-weight:bold;text-align:right;padding-right:2px}.x{width:8%;text-align:center;font-weight:bold}
      .n{font-size:1.2em;font-weight:bold;word-break:break-word}
      tr.sep td{border-bottom:1px dotted #000;padding:0;height:2px}
      .note{margin-top:6px;border:1px dashed #000;padding:4px;font-weight:bold}
      .foot{margin-top:8px;font-size:.9em}
    </style></head>
    <body>
      <div class="c lodge">${l(e)}</div>
      <span class="title">${l(t)}</span>
      <div class="where">${l(n)}</div>
      <div class="meta"><span>${r?`Order #${l(r)}`:``}</span><span>${l(p)}</span></div>
      <div class="meta"><span>${l(f)}</span>${i?`<span>${l(i)}</span>`:``}</div>
      <hr><table>${h}</table><hr>
      <div class="meta"><b>Items: ${s.length}</b><b>Total qty: ${m}</b></div>
      ${a?`<div class="note">NOTE: ${l(a)}</div>`:``}
      <hr class="d"><div class="c foot">*** Kitchen copy ***</div>
    </body></html>`),g.document.close(),g.focus(),g.print(),!0):!1}export{d as a,s as c,u as i,r as n,o,c as r,a as s,n as t};