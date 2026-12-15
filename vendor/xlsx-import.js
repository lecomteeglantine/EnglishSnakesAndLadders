/* First-sheet XLSX importer, no network dependencies. */
window.readSLWorkbook=async function(file){
 if(file.size>5000000)throw Error('Excel file exceeds 5 MB.');
 const bytes=new Uint8Array(await file.arrayBuffer()),dv=new DataView(bytes.buffer);
 const u16=i=>dv.getUint16(i,true),u32=i=>dv.getUint32(i,true);
 let e=-1;for(let i=bytes.length-22;i>=Math.max(0,bytes.length-65557);i--)if(u32(i)===0x06054b50&&i+22+u16(i+20)===bytes.length){e=i;break}
 if(e<0)throw Error('Invalid XLSX file. Save it as .xlsx in Excel.');
 const files=new Map(),count=u16(e+10);let p=u32(e+16);
 if(count>2000)throw Error('Workbook contains too many files.');
 const dec=new TextDecoder();
 for(let i=0;i<count;i++){if(p+46>bytes.length||u32(p)!==0x02014b50)throw Error('Invalid ZIP directory');const method=u16(p+10),size=u32(p+20),rawSize=u32(p+24),nl=u16(p+28),xl=u16(p+30),cl=u16(p+32),off=u32(p+42),name=dec.decode(bytes.subarray(p+46,p+46+nl));files.set(name,{method,size,rawSize,off});p+=46+nl+xl+cl}
 async function xml(name,optional=false){const f=files.get(name);if(!f){if(optional)return null;throw Error('Missing workbook component: '+name)}if(f.rawSize>16000000||f.off+30>bytes.length||u32(f.off)!==0x04034b50)throw Error('Invalid or oversized workbook component');const start=f.off+30+u16(f.off+26)+u16(f.off+28);if(start+f.size>bytes.length)throw Error('Truncated workbook');let data=bytes.subarray(start,start+f.size);if(f.method===8){if(typeof DecompressionStream==='undefined')throw Error('Use Chrome or Edge, or import CSV instead.');const reader=new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();let chunks=[],total=0;try{for(;;){const {value,done}=await reader.read();if(done)break;total+=value.length;if(total>16000000)throw Error('Workbook component too large');chunks.push(value)}}finally{await reader.cancel().catch(()=>{})}data=new Uint8Array(total);let at=0;for(const c of chunks){data.set(c,at);at+=c.length}}else if(f.method!==0)throw Error('Unsupported XLSX compression');const doc=new DOMParser().parseFromString(dec.decode(data),'application/xml');if(doc.getElementsByTagName('parsererror').length)throw Error('Malformed workbook XML');return doc}
 const tags=(node,name)=>Array.from(node.getElementsByTagNameNS('*',name));
 const wb=await xml('xl/workbook.xml'),sheet=tags(wb,'sheet')[0];if(!sheet)throw Error('No worksheet in workbook');
 const rel=await xml('xl/_rels/workbook.xml.rels'),rid=sheet.getAttribute('r:id')||sheet.getAttributeNS('http://schemas.openxmlformats.org/officeDocument/2006/relationships','id'),target=tags(rel,'Relationship').find(r=>r.getAttribute('Id')===rid)?.getAttribute('Target');if(!target)throw Error('Worksheet not found');
 const parts=(target.startsWith('/')?target.slice(1):'xl/'+target).split('/'),normalized=[];for(const part of parts){if(part==='..')normalized.pop();else if(part!=='.')normalized.push(part)}
 const ws=await xml(normalized.join('/')),shared=await xml('xl/sharedStrings.xml',true),strings=shared?tags(shared,'si').map(si=>tags(si,'t').map(t=>t.textContent).join('')):[];
 const rows=[];for(const row of tags(ws,'row')){const values=[];for(const c of tags(row,'c')){const letters=(c.getAttribute('r')||'').match(/^[A-Z]+/)?.[0];if(!letters)continue;let col=0;for(const l of letters)col=col*26+l.charCodeAt(0)-64;col--;if(col>20)continue;const type=c.getAttribute('t'),v=tags(c,'v')[0]?.textContent||'';values[col]=type==='s'?strings[Number(v)]||'':type==='inlineStr'?tags(c,'t').map(t=>t.textContent).join(''):v}if(values.some(v=>String(v||'').trim()))rows.push(Array.from({length:values.length},(_,i)=>values[i]||''));if(rows.length>301)throw Error('Maximum 300 questions plus a header.')}
 return rows;
};