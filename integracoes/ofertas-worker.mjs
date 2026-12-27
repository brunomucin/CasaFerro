// Cloudflare Worker. Secrets: SERPAPI_KEY, ACCESS_CODE (random, 16+ chars).
export default {
 async fetch(req, env) {
 const origin='https://brunomucin.github.io';
 const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'Authorization, Content-Type','Cache-Control':'no-store'};
 const reply=(data,status=200)=>Response.json(data,{status,headers});
 if(req.headers.get('Origin')!==origin)return reply([],403);
 if(req.method==='OPTIONS')return new Response(null,{headers});
 if(req.method!=='POST'||!env.SERPAPI_KEY||!(env.ACCESS_CODE?.length>=16)||req.headers.get('Authorization')!=='Bearer '+env.ACCESS_CODE)return reply([],401);
 try{
 const {q}=await req.json();
 if(typeof q!=='string'||!q.trim()||q.length>130)return reply([],400);
 const params=new URLSearchParams({engine:'google_shopping',q:q.trim(),gl:'br',hl:'pt',google_domain:'google.com.br',api_key:env.SERPAPI_KEY});
 const res=await fetch('https://serpapi.com/search.json?'+params);
 const data=await res.json();
 if(!res.ok||data.error)return reply([],502);
 const offers=[];
 for(const item of data.shopping_results||[]){
 const {title,source,price,extracted_price:value,thumbnail,product_link,rating,reviews}=item;
 if(!title||!source||!/^R\$/.test(price)||!(value>0)||!Number.isFinite(value)||!/^https:\/\//.test(product_link))continue;
 offers.push({title,source,value,thumbnail,product_link,rating,reviews});
 }
 return reply(offers.slice(0,6));
 }catch{return reply([],502)}
 }
};