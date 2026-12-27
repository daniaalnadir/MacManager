const $ = selector => document.querySelector(selector);
const wave = $('#wave');
for (let i=0; i<105; i++) {
  const t=i/104;
  const path=document.createElementNS('http://www.w3.org/2000/svg','path');
  path.setAttribute('d',`M-25 ${235+t*550} C250 ${295+t*55} 275 ${830-t*430} 705 ${675+t*44} S1200 ${160+t*565} 1625 ${385+t*295-97*Math.sin(t*6)}`);
  path.setAttribute('opacity', .12+.58*Math.pow(Math.cos(t*8),6));
  wave.append(path);
}
const captions=[
  $('.caption').textContent,
  'Check the five live resource graphs and see which tasks are doing the most work.',
  'Compare performance and efficiency cores, then inspect activity on each core.',
  'Check memory pressure, swap and the tasks using the most resident memory.',
  'Trace a spike across five minutes, one hour or up to 24 hours of this session.',
  'Look for sustained slowdowns and see which apps are using CPU and GPU.'
];
const buttons=[...document.querySelectorAll('#views button')];
buttons.forEach((button,index)=>{
  button.setAttribute('aria-pressed',index===0);
  button.onclick=()=>{
    buttons.forEach(other=>other.setAttribute('aria-pressed',button===other));
    const file='assets/'+button.dataset.file+'.png';
    $('.screen').href=file;
    $('#preview').src=file;
    $('#preview').alt='MacManager '+button.textContent+' with example readings';
    $('.caption').textContent=captions[index];
  };
});
const slider=$('#cores');
for(let i=0;i<10;i++) $('#bars').append(document.createElement('i'));
slider.oninput=()=>{
  const n=Number(slider.value);
  [...$('#bars').children].forEach((bar,index)=>bar.classList.toggle('on',index<n));
  $('#corelabel').textContent=n+' of 10 cores busy';
  $('output').textContent=n*10+'%';
};
slider.oninput();
const repository = 'daniaalnadir/MacManager';
const api = 'https://api.github.com/repos/' + repository;
const options = {credentials:'omit', referrerPolicy:'no-referrer'};

// The HTML links to GitHub's latest release even without JavaScript or API access.
async function loadRelease() {
  const response = await fetch(api + '/releases/latest', {...options, cache:'no-cache'});
  if (!response.ok) return;
  const {tag_name:tag, assets, draft, prerelease} = await response.json();
  if (draft || prerelease || !/^v[0-9]+[.][0-9]+[.][0-9]+$/.test(tag) || !Array.isArray(assets)) return;

  const releases = 'https://github.com/' + repository + '/releases';
  const name = 'MacManager-' + tag + '-macOS-universal.zip';
  const ready = file => assets.some(asset => asset.state === 'uploaded' && asset.name === file);
  if (!ready(name) || !ready(name + '.sha256')) return;

  $('#version').textContent = tag;
  $('#notes').href = releases + '/tag/' + tag;
  for (const button of document.querySelectorAll('a.cta')) {
    button.href = releases + '/download/' + tag + '/' + name;
  }
}
loadRelease().catch(() => {}); // Keep the working HTML fallback on network errors.

fetch(api, options)
  .then(response=>response.ok?response.json():null)
  .then(repo=>{
    if (!Number.isInteger(repo?.stargazers_count)) return;
    $('#stars span').textContent=repo.stargazers_count.toLocaleString();
    $('#stars').setAttribute('aria-label',repo.stargazers_count+' stars');
    $('#stars').hidden=false;
  }).catch(()=>{}); // The repository link works even when GitHub rate limits the count.
