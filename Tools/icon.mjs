// Original vector mark. Export with a standard SVG rasterizer at 1024 by 1024.
import { writeFileSync } from 'node:fs'
writeFileSync("Rillcut.svg",`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
 <radialGradient id="a" cx=".71" cy=".87" r=".95"><stop stop-color="#321a57"/><stop offset=".75" stop-color="#101018"/><stop offset="1" stop-color="#060609"/></radialGradient>
 <linearGradient id="b" x1="0.23" x2="0.95" y1="0.05" y2=".85"><stop stop-color="#f4dcff"/><stop offset=".42" stop-color="#c996ff"/><stop offset="1" stop-color="#7746ff"/></linearGradient>
 <linearGradient id="c" x1=".25" x2=".38" y1="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#e6d9ff"/></linearGradient>
</defs>
<path fill="url(#a)" d="M0 0H1024V1024H0Z"/>
<g transform="translate(0 0)">
 <path fill="url(#c)" d="M204 314Q204 164 342 227L562 335L327 793Q204 838 204 695Z"/>
 <path fill="url(#b)" d="M642 376L805 457C862 486 860 548 805 575L433 764Z"/>
 <path fill="url(#b)" d="M739 104C755 195 790 230 878 245C790 260 755 295 739 386C722 295 687 260 600 245C687 230 722 195 739 104Z"/>
</g></svg>`)
