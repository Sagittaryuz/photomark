// Static CSS only. The matching CSP digest is checked in the landing tests.
export const landingStyle = `<style>*{box-sizing:border-box}
:root{color-scheme:dark;background:#000;color:#f5f5f7;font:106.25%/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
body{margin:0;padding:clamp(20px,5vw,32px);overflow-wrap:anywhere}
main{max-width:40rem;margin:0 auto;padding-block:clamp(1rem,5vh,4rem)}
h1,h2{line-height:1.15;letter-spacing:-.025em;text-wrap:balance}
h1{font-size:clamp(1.375rem,7.5vw,2.125rem);margin:0 0 .65em}
h2{font-size:1.25rem;margin:1.65em 0 .5em}
p{margin:.8em 0;color:#c7c7cc}
a{color:#ffdb35;text-underline-offset:.2em;touch-action:manipulation}
a:active{color:#fff}
a:focus-visible{outline:3px solid currentColor;outline-offset:5px}
.handoff{max-width:25rem;text-align:center;padding-block:clamp(1rem,10vh,6rem);text-wrap:pretty}
.handoff a{display:block;min-height:48px;margin:1.65rem 0;padding:.9rem 1.15rem;border-radius:2rem;background:#ffd60a;color:#111;font-weight:650;line-height:1.3;text-decoration:none}
.handoff a:focus-visible{outline-color:#fff}
.handoff a:active{background:#e6bf00}
.handoff p:last-child{font-size:.94rem}
@media(prefers-reduced-motion:no-preference){
.handoff a{transition:transform 160ms ease-out}
.handoff a:active{transform:scale(.97);transition:none}}
@media(prefers-contrast:more){p{color:#fff}.handoff a{color:#000}}
@media(forced-colors:active){.handoff a{border:2px solid LinkText}}</style>`;
export const landingPolicy = "default-src 'none'; style-src 'sha256-n1HLxFoNWBTbnh3WfwJLHcFUzT2eI4iDfpZv4DVFLDI='; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
