// Cloudflare Worker. Secrets: ACCESS_CODE (random, 16+ chars).
export default {
 async fetch(req, env) {
 const here=new URL(req.url),origin=here.origin;
 if(here.pathname!=='/api/ofertas')return new Response('Not found',{status:404});
 const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Methods':'POST, OPTIONS','Access-Control-Allow-Headers':'Authorization, Content-Type','Cache-Control':'no-store'};
 const reply=(data,status=200)=>Response.json(data,{status,headers});
 if(req.method==='GET')return reply(env.ACCESS_CODE?.length>=16?sources.filter(([id])=>enabled(env,id)):[]);
 if(req.headers.get('Origin')!==origin)return reply([],403);
 if(req.method==='OPTIONS')return new Response(null,{headers});
 if(req.method!=='POST'||!(env.ACCESS_CODE?.length>=16)||req.headers.get('Authorization')!=='Bearer '+env.ACCESS_CODE)return reply([],401);
 try{
 const {q,id}=await req.json();
 if(typeof q!=='string'||!q.trim()||q.length>130)return reply([],400);
 const entry=sources.find(([name])=>name===id);
 if(!entry)return reply([],400);
 return reply(await lookup(env,id,entry[1],q.trim()));
 }catch{return reply([],400)}
 }
};
const sources=[['ML','Mercado Livre'],['SHOPEE','Shopee'],['ALI','AliExpress'],['TIKTOK','TikTok Shop']];
const enc=s=>new TextEncoder().encode(s);
const hex=b=>Array.from(new Uint8Array(b),n=>n.toString(16).padStart(2,'0')).join('');
async function post(url,body,headers){
 const res=await fetch(url,{method:'POST',body,headers,signal:AbortSignal.timeout(12000),redirect:'error'});
 if(!res.ok)throw Error();return res.json()
}
async function ali(e,q){
 const p={app_key:e.ALI_KEY,method:'aliexpress.affiliate.product.query',timestamp:String(Date.now()),format:'json',sign_method:'sha256',keywords:q,ship_to_country:'BR',target_currency:'BRL',target_language:'PT',page_size:'10'};
 if(e.ALI_TRACKING_ID)p.tracking_id=e.ALI_TRACKING_ID;
 const key=await crypto.subtle.importKey('raw',enc(e.ALI_SECRET),{name:'HMAC',hash:'SHA-256'},false,['sign']);
 p.sign=hex(await crypto.subtle.sign('HMAC',key,enc(Object.keys(p).sort().map(k=>k+p[k]).join('')))).toUpperCase();
 const data=await post('https://api-sg.aliexpress.com/sync',new URLSearchParams(p),{'Content-Type':'application/x-www-form-urlencoded'});
 const result=data.aliexpress_affiliate_product_query_response?.resp_result;
 if(String(result?.resp_code)!=='200'||!result.result)throw Error();
 const list=result.result.products?.product??(Number(result.result.current_record_count)===0?[]:null);
 return list.filter(x=>x.target_sale_price_currency==='BRL').map(x=>({title:x.product_title,value:+x.target_sale_price,thumbnail:x.product_main_image_url,product_link:x.product_detail_url,review:x.evaluate_rate}))
}
async function shopee(e,q){
 const t=Math.floor(Date.now()/1000),body=JSON.stringify({query:'{productOfferV2(keyword:'+JSON.stringify(q)+',limit:10){nodes{productName priceMin imageUrl productLink ratingStar}}}'});
 const sig=hex(await crypto.subtle.digest('SHA-256',enc(e.SHOPEE_KEY+t.toString()+body+e.SHOPEE_SECRET)));
 const d=await post('https://open-api.affiliate.shopee.com.br/graphql',body,{'Content-Type':'application/json',Authorization:'SHA256 Credential='+e.SHOPEE_KEY+', Timestamp='+t+', Signature='+sig});
 if(d.errors?.length)throw Error();
 return d.data.productOfferV2.nodes.map(x=>({title:x.productName,value:+x.priceMin,thumbnail:x.imageUrl,product_link:x.productLink,review:+x.ratingStar>0?'★ '+x.ratingStar:''}))
}
// Optional per-store service bindings (ML, TIKTOK etc.):
// POST /search {q,country:"BR",currency:"BRL"} -> array in relevance order,
// {title,value:number in BRL,thumbnail,product_link,review?}. No shared tokens.
async function lookup(e,id,source,q){
 try{
 let list;
 if(e[id]?.fetch){
 const res=await e[id].fetch('https://internal/search',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({q,country:'BR',currency:'BRL'}),signal:AbortSignal.timeout(12000)});
 if(!res.ok)throw Error();list=await res.json()
 }else if(id==='ML'&&e.ML_TOKEN)list=await mercado(e,q);
 else if(id==='ALI'&&e.ALI_KEY&&e.ALI_SECRET)list=await ali(e,q);
 else if(id==='SHOPEE'&&e.SHOPEE_KEY&&e.SHOPEE_SECRET)list=await shopee(e,q);
 else return {source,status:'offline'};
 if(!Array.isArray(list))throw Error();
 if(!list.length)return {source,status:'empty'};
 const x=list.find(o=>o.title&&Number.isFinite(o.value)&&o.value>0&&/^https:\/\//.test(o.product_link));
 if(!x)return {source,status:'unpriced'};
 return {source,status:'ok',title:x.title,value:x.value,thumbnail:x.thumbnail,product_link:x.product_link,review:x.review}
 }catch{return {source,status:'error'}}
}
function enabled(e,id){
 return Boolean(e[id]?.fetch||(id==='ML'&&e.ML_TOKEN)||(id==='SHOPEE'&&e.SHOPEE_KEY&&e.SHOPEE_SECRET)||(id==='ALI'&&e.ALI_KEY&&e.ALI_SECRET))
}
async function mercado(e,q){
 const signal=AbortSignal.timeout(12000);
 async function get(path){
  const r=await fetch('https://api.mercadolibre.com/products/'+path,{signal,redirect:'error',headers:{Authorization:'Bearer '+e.ML_TOKEN}});
  if(!r.ok)throw Error();
  return r.json()
 }
 const data=await get('search?'+new URLSearchParams({site_id:'MLB',status:'active',q,limit:'3'}));
 if(!Array.isArray(data.results))throw Error();
 const items=data.results.slice(0,3);
 if(!items.length)return [];
 const records=await Promise.allSettled(items.map(async item=>{
  if(!/^MLB[0-9]+$/.test(item.id))throw Error();
  const detail=item.buy_box_winner?item:await get(item.id);
  const winner=detail.buy_box_winner;
  return {title:detail.name||item.name,value:winner?.currency_id==='BRL'?Number(winner.price):null,
    product_link:'https://www.mercadolivre.com.br/p/'+item.id,thumbnail:detail.pictures?.[0]?.url||item.pictures?.[0]?.url}
 }));
 const good=records.filter(x=>x.status==='fulfilled').map(x=>x.value);
 if(!good.length)throw Error();
 return good
}
