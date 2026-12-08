import {mkdirSync,copyFileSync,readdirSync} from 'node:fs';
import {join} from 'node:path';
const out='public/ocr';mkdirSync(out,{recursive:true});
copyFileSync('node_modules/tesseract.js/dist/worker.min.js',join(out,'worker.min.js'));
for(const name of readdirSync('node_modules/tesseract.js-core').filter(n=>n.endsWith('.wasm.js')||n.endsWith('.wasm')))copyFileSync(join('node_modules/tesseract.js-core',name),join(out,name));
copyFileSync('node_modules/@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz',join(out,'eng.traineddata.gz'));
copyFileSync('node_modules/tesseract.js-core/LICENSE',join(out,'CORE-LICENSE.txt'));
copyFileSync('node_modules/tesseract.js/LICENSE.md',join(out,'TESSERACT-JS-LICENSE.txt'));

