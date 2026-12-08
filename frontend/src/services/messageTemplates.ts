export const messageTemplates={
 'Weather Advisory':'Weather Advisory: Please remain alert and follow official shelter instructions. Staff will provide updates as conditions change.',
 'Accommodation Update':'Accommodation Update: Please check your assigned shelter space and follow staff instructions for any changes.',
 'Supply Request':'Supply Request: Please state the item, quantity, and urgency so shelter staff can assist you.',
 'Volunteer Notice':'Volunteer Notice: Volunteers are requested to coordinate with shelter staff before assisting in designated areas.',
 'System Announcement':'System Announcement: Please check ScanSafe for the latest official shelter updates and instructions.'
};
export function announcementDefaults(body:string){if(/emergency|warning|evacuat/i.test(body))return {title:'Emergency Announcement',level:'urgent',category:'emergency'};if(/weather|storm|rain|typhoon/i.test(body))return {title:'Weather Advisory',level:'warning',category:'announcement'};if(/accommodation|assigned|shelter space/i.test(body))return {title:'Accommodation Update',level:'info',category:'accommodation'};return {title:'Shelter Announcement',level:'info',category:'announcement'}}

