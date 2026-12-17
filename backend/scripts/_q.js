require('dotenv').config();
(async()=>{
const pool=await require('../src/config/connection').getPool();
const q=async s=>(await pool.request().query(s)).recordset;
const tabs=process.argv.slice(2);
for(const t of tabs){
 const c=await q(`SELECT c.name, ty.name ty, c.max_length ml, c.is_nullable nl, c.is_identity id, dc.definition df FROM sys.columns c JOIN sys.types ty ON ty.user_type_id=c.user_type_id LEFT JOIN sys.default_constraints dc ON dc.object_id=c.default_object_id WHERE c.object_id=OBJECT_ID('dbo.${t}') ORDER BY c.column_id`);
 console.log('## '+t+'\n'+c.map(x=>`${x.name} ${x.ty}${x.ty.includes('char')?'('+x.ml+')':''}${x.nl?'':' NN'}${x.id?' ID':''}${x.df?' ='+x.df:''}`).join('\n'));
}
process.exit(0)})().catch(e=>{console.error(e.message);process.exit(1)});
