require('dotenv').config();
(async()=>{
const pool=await require('../src/config/connection').getPool();
const q=async s=>(await pool.request().query(s)).recordset;
for(const s of process.argv.slice(2)){console.log('>> '+s);console.log(JSON.stringify(await q(s),(k,v)=>v,0).slice(0,6000));}
process.exit(0)})().catch(e=>{console.error(e.message);process.exit(1)});
