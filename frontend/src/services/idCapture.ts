// Recognition candidates are suggestions, not proof of identity or document authenticity.
export function idNumberCandidate(text:string,idType:string,confidence=100):string|null{
 if(!Number.isFinite(confidence)||confidence<60)return null;
 const unique=(xs:string[])=>{const items=[...new Set(xs)];return items.length===1?items[0]:null};
 if(idType==='National ID'){
  // Accept a unique printed 16-digit card number (PCN); never infer missing digits.
  const matches=Array.from(text.matchAll(/(?<!\d)(?:\d{4}[ \t-]*){3}\d{4}(?!\d)/g),m=>m[0].replace(/[^0-9]/g,''));
  return unique(matches);
 }
 const matches=Array.from(text.matchAll(/(?:ID\s*(?:NO\.?|NUMBER)|LICENSE\s*(?:NO\.?|NUMBER)|PASSPORT\s*(?:NO\.?|NUMBER)|CARD\s*(?:NO\.?|NUMBER))\s*[:#]?\s*([A-Z0-9][A-Z0-9/-]{3,39})/gi),m=>m[1].toUpperCase()).filter(v=>/\d/.test(v));
 return unique(matches);
}
export function validateIdNumber(idType:string,value:string){
 const v=value.trim();
 if(idType==='National ID'&&!/^\d{16}$/.test(v.replace(/[- ]/g,'')))throw Error('National ID card number must contain exactly 16 digits.');
 if(idType!=='National ID'&&(!/^[A-Za-z0-9][A-Za-z0-9 /-]{1,39}$/.test(v)))throw Error('Enter the printed ID number (2-40 letters, numbers, spaces, hyphens or slashes).');
}
export function checkFrame(image:ImageData){
 let total=0,squared=0,n=0,edges=0;
 const {data,width,height}=image;const luminance=(p:number)=>data[p]*.299+data[p+1]*.587+data[p+2]*.114;
 for(let y=4;y<height-4;y+=4)for(let x=4;x<width-4;x+=4){const i=(y*width+x)*4,v=luminance(i);total+=v;squared+=v*v;n++;edges+=Math.abs(v-luminance(i+16))}
 if(!n)return 'Image is empty. Capture again.';
 const mean=total/n,contrast=Math.sqrt(Math.max(0,squared/n-mean*mean));
 if(mean<35)return 'Image is too dark. Improve lighting and retake.';
 if(mean>238)return 'Image is too bright or overexposed. Reduce glare and retake.';
 if(contrast<13||edges/n<2)return 'Image has too little visible detail. Bring the ID into focus and retake.';
 return '';
}
function decode(url:string):Promise<HTMLImageElement>{return new Promise((resolve,reject)=>{const im=new Image();im.onload=()=>resolve(im);im.onerror=()=>reject(Error('Captured image could not be read.'));im.src=url})}
export async function combineIdImages(front:string,back?:string):Promise<File>{
 const imgs=await Promise.all([front,...(back?[back]:[])].map(decode));
 // Retain both sides in one private media record, using the existing 2 MB limit.
 for(const width of [1600,1400,1200,1000]){
  const c=document.createElement('canvas'),heights=imgs.map(i=>Math.round(i.naturalHeight*width/i.naturalWidth));
  c.width=width;c.height=heights.reduce((a,b)=>a+b,0)+(imgs.length>1?16:0);const ctx=c.getContext('2d');if(!ctx)throw Error('Image processing unavailable.');
  ctx.fillStyle='#fff';ctx.fillRect(0,0,c.width,c.height);let y=0;imgs.forEach((i,j)=>{ctx.drawImage(i,0,y,width,heights[j]);y+=heights[j]+16});
  for(const quality of [.92,.85,.76]){const blob=await new Promise<Blob|null>(r=>c.toBlob(r,'image/jpeg',quality));if(blob&&blob.size<=2*1024*1024&&blob.size>0)return new File([blob],'captured-id.jpg',{type:'image/jpeg'})}
 }
 throw Error('Captured ID exceeds the size limit. Retake in a clear frame.');
}
export async function recognizeIdNumber(image:string,idType:string){
 const {createWorker,PSM}=await import('tesseract.js');
 const base=new URL('./ocr/',document.baseURI).href;
 const worker=await createWorker('eng',1,{workerPath:base+'worker.min.js',corePath:base,langPath:base,cacheMethod:'none',workerBlobURL:false});
 try{await worker.setParameters({tessedit_pageseg_mode:PSM.SPARSE_TEXT});const {data}=await worker.recognize(image);return idNumberCandidate(data.text,idType,data.confidence)}finally{await worker.terminate()}
}

