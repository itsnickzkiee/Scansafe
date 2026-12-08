import {backend} from './supabase';
export function confirmationEmail(value:string){const email=value.trim().toLowerCase();if(email.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))throw Error('Enter the original registration email first.');return email}
export async function resendRegistrationConfirmation(value:string){const email=confirmationEmail(value);try{await backend().auth.resend({type:'signup',email})}catch{/* Do not disclose account existence or email status. */}return 'If this email is eligible for confirmation, check the inbox and spam folder. If no message arrives, contact the authorized ScanSafe administrator.'}

