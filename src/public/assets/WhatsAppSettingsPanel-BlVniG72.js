import{n as e,r as t}from"./rolldown-runtime-hePW80VL.js";import{t as n}from"./react-CwJFpaho.js";import{t as r}from"./jsx-runtime-NZYk81nU.js";import{t as i,tt as a}from"./index-CGeFe_cD.js";import{i as o,n as s,o as c}from"./api-7PwZYcsY.js";var l=t(n(),1),u={waAutoBooking:{label:`Booking confirmation`,body:`Hotel Booking Confirmation

Dear Customer {{1}},

Thank you for choosing {{2}}! Your booking is confirmed.

Room No: {{3}}
Check-in: {{4}}
Check-out: {{5}}

Advance Paid: ₹{{6}}
Balance Due: ₹{{7}}

Additional Information: {{8}}

Directions: {{9}}
Contact: {{10}}

We look forward to welcoming you!`},waAutoWalkin:{label:`Walk-in welcome`,body:`Walk-in Booking Confirmation

Dear {{1}}, welcome to {{2}}!  🎉

Your check-in has been completed successfully, and your room is ready.

Booking ID: {{3}}
Room Number: {{4}}
Check-in Date: {{5}}
Check-out Date: {{6}}
Advance Paid: ₹{{7}}
Balance Due: ₹{{8}}

{{9}}

Need anything during your stay? Please contact us at {{10}}. We're happy to help.

Wishing you a warm and restful stay!`},waAutoCancel:{label:`Booking cancelled`,body:`Hotel Booking Cancellation

Dear Customer {{1}},

{{2}}

Your booking has been cancelled as per your request.

Booking Details:
Booking ID: {{3}}
Room No: {{4}}
Check-in: {{5}}
Check-out: {{6}}

Cancellation Reason: {{7}}

Refund Details: {{8}}

Your refund will be processed within a few business days.

If you did not request this cancellation, please contact us at {{9}}.

We hope to welcome you another time.`},waAutoBill:{label:`Bill link`,body:`Hotel Bill – {{1}}

Dear Guest {{2}},

Thank you for staying with us! Your bill for Booking No. {{3}} is ready.

Total Amount: ₹{{4}}
Stay Duration: {{5}} to {{6}}

View / Download Your Bill:
{{7}}

For any queries, please feel free to contact us.

Thank you for choosing us!`},waAutoReceipt:{label:`Advance receipt`,body:`Hotel Advance Payment Receipt

Hello {{1}},

Thank you for your payment to {{2}}.

Your advance payment has been received successfully.

Receipt No.: {{3}}
Amount Paid: ₹{{4}}
Payment Method: {{5}}

View / Download Receipt:
{{6}}

We look forward to welcoming you!

Thank you for choosing us.`}};function d(e){let t=e?.name||`Your Hotel`,n=e?.phone||e?.whatsappNumber||`+91 98765 43210`,r=`https://your-hotel.example/public/…`;return{waAutoBooking:[`Rahul Patil`,t,`204 | Booking ID: BK-0042`,`23 Nov 2026 12:00 PM`,`25 Nov 2026 11:00 AM`,`2000.00`,`3500.00`,`Download your advance receipt here: ${r}`,`Open in Maps`,n],waAutoWalkin:[`Rahul Patil`,t,`BK-0042`,`204`,`23 Nov 2026 12:15 PM`,`25 Nov 2026 12:15 PM`,`2000.00`,`3500.00`,`Download your advance receipt here: ${r}`,n],waAutoCancel:[`Rahul Patil`,t,`BK-0042`,`204`,`23 Nov 2026`,`25 Nov 2026`,`Change of plans`,`Refund: Rs 2000.00 via UPI`,n],waAutoBill:[t,`Rahul Patil`,`BK-0042`,`5500.00`,`23 Nov 2026`,`25 Nov 2026`,r],waAutoReceipt:[`Rahul Patil`,t,`AR-0017`,`2000.00`,`UPI`,r]}}function f(e,t){let n=u[e],r=d(t)[e];return!n||!r?``:n.body.replace(/\{\{(\d+)\}\}/g,(e,t)=>r[Number(t)-1]??``)}function p(e){return u[e]?.label||``}var m=e({WA_MESSAGES:()=>g,default:()=>y}),h=r(),g=[{key:`waAutoBooking`,group:`Bookings`,title:`Booking confirmation`,note:`When a booking is saved.`},{key:`waAutoWalkin`,group:`Bookings`,title:`Walk-in welcome`,note:`When a walk-in guest is checked in.`},{key:`waAutoCancel`,group:`Bookings`,title:`Booking cancelled`,note:`When a booking is cancelled.`},{key:`waAutoBill`,group:`Billing`,title:`Bill link`,note:`As soon as a bill is issued.`},{key:`waAutoReceipt`,group:`Billing`,title:`Advance receipt`,note:`When an advance is taken. The booking confirmation already has a receipt link.`}],_=[`Bookings`,`Billing`];function v({label:e,auto:t,busy:n,onPick:r}){return(0,h.jsxs)(`div`,{className:`wa-mode`,role:`radiogroup`,"aria-label":e,children:[(0,h.jsx)(`button`,{type:`button`,role:`radio`,"aria-checked":t,className:`wa-mode__opt${t?` wa-mode__opt--active`:``}`,disabled:n,onClick:()=>!t&&r(!0),children:`Auto`}),(0,h.jsx)(`button`,{type:`button`,role:`radio`,"aria-checked":!t,className:`wa-mode__opt${t?``:` wa-mode__opt--active`}`,disabled:n,onClick:()=>t&&r(!1),children:`Manual`})]})}function y({lodge:e,onChange:t}){let n=a()?.token,[r,u]=(0,l.useState)(null),[d,m]=(0,l.useState)(``),[y,b]=(0,l.useState)(``),[x,S]=(0,l.useState)(null);(0,l.useEffect)(()=>{if(!x)return;let e=e=>e.key===`Escape`&&S(null);return window.addEventListener(`keydown`,e),()=>window.removeEventListener(`keydown`,e)},[x]),(0,l.useEffect)(()=>{o(`/me/settings`,{token:n}).then(u).catch(e=>m(e instanceof s?e.message:`Could not load these settings.`))},[]);let C=async(e,r)=>{b(e),m(``);try{let i=await c(`/me/settings`,{[e]:r},{token:n});u(i),t?.(i)}catch(e){m(e instanceof s?e.message:`Could not save this change.`)}finally{b(``)}};if(!r)return(0,h.jsx)(`div`,{className:`dash-card`,children:d?(0,h.jsx)(`div`,{className:`dash-state`,children:d}):(0,h.jsx)(i,{inline:!0,label:`Loading WhatsApp settings`})});let w=g.filter(e=>r[e.key]).length;return(0,h.jsxs)(`div`,{className:`dash-card wa-settings`,children:[(0,h.jsxs)(`header`,{className:`wa-settings__head`,children:[(0,h.jsxs)(`div`,{children:[(0,h.jsx)(`h2`,{className:`wa-settings__title`,children:`WhatsApp messages`}),(0,h.jsxs)(`p`,{className:`wa-settings__hint`,children:[(0,h.jsx)(`strong`,{children:`Auto`}),` sends the message by itself. `,(0,h.jsx)(`strong`,{children:`Manual`}),` adds a Send button on the booking or bill.`]})]}),(0,h.jsxs)(`span`,{className:`wa-settings__count`,"aria-live":`polite`,children:[w,` auto · `,g.length-w,` manual`]})]}),d&&(0,h.jsx)(`div`,{className:`wa-settings__error`,role:`alert`,children:d}),_.map(e=>(0,h.jsxs)(`section`,{className:`wa-settings__group`,"aria-labelledby":`wa-group-${e}`,children:[(0,h.jsx)(`h3`,{className:`wa-settings__group-title`,id:`wa-group-${e}`,children:e}),(0,h.jsx)(`ul`,{className:`wa-settings__list`,children:g.filter(t=>t.group===e).map(({key:e,title:t,note:n})=>(0,h.jsxs)(`li`,{className:`wa-settings__row`,children:[(0,h.jsxs)(`div`,{className:`wa-settings__text`,children:[(0,h.jsx)(`span`,{className:`wa-settings__name`,children:t}),(0,h.jsx)(`span`,{className:`wa-settings__note`,children:n})]}),(0,h.jsxs)(`div`,{className:`wa-settings__actions`,children:[(0,h.jsx)(`button`,{type:`button`,className:`wa-settings__preview`,onClick:()=>S(e),children:`Preview`}),(0,h.jsx)(v,{label:`${t}: send automatically or manually`,auto:r[e],busy:y===e,onPick:t=>C(e,t)})]})]},e))})]},e)),x&&(0,h.jsx)(`div`,{className:`wa-preview`,role:`presentation`,onClick:()=>S(null),children:(0,h.jsxs)(`div`,{className:`wa-preview__dialog`,role:`dialog`,"aria-modal":`true`,"aria-labelledby":`wa-preview-title`,onClick:e=>e.stopPropagation(),children:[(0,h.jsxs)(`header`,{className:`wa-preview__head`,children:[(0,h.jsx)(`h3`,{id:`wa-preview-title`,children:p(x)}),(0,h.jsx)(`button`,{type:`button`,className:`wa-preview__close`,"aria-label":`Close preview`,onClick:()=>S(null),children:`×`})]}),(0,h.jsx)(`div`,{className:`wa-preview__chat`,children:(0,h.jsx)(`div`,{className:`wa-preview__bubble`,children:f(x,e)})}),(0,h.jsx)(`p`,{className:`wa-preview__foot`,children:`A sample with demo guest details. Nothing is sent, and the real message uses the guest's own details.`})]})})]})}export{m as n,g as t};