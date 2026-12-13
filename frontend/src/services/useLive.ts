import {useMapRead} from '../hooks/useMapRead';
import type {SyncScope} from './syncSignals';
// Existing manual consumers stay manual unless explicitly opted into background synchronization.
export function useLive<T>(load:()=>Promise<T>,interval=0,scope?:SyncScope){
 return useMapRead(load,interval,true,scope,true);
}
