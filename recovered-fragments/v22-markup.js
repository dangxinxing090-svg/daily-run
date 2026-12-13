const ICON = {
  target: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><circle cx="8" cy="8" r="6"/><circle cx="8" cy="8" r="2.4"/></svg>',
  edit: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M11.2 2.6 13.4 4.8 5.6 12.6 2.8 13.2 3.4 10.4z"/></svg>',
  ruler: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><rect x="1.8" y="5.2" width="12.4" height="5.6" rx="1.4"/><path d="M4.8 5.2v2M8 5.2v2.6M11.2 5.2v2"/></svg>',
  run: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="10.2" cy="3" r="1.5"/><path d="M6 6.4 8.6 5l2 2.4 2.2.6M8.6 5 7.4 8.6l2.6 1.8-.6 3.4M7.4 8.6 4.4 10l-1.6 2.6"/></svg>',
  trend: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2 11.4 6 7l2.6 2.4L14 4"/></svg>',
  route: '<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3.5" width="14" height="13" rx="3"/><path d="M3 8h14"/></svg>',
  list: '<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M6.5 6h9M6.5 10h9M6.5 14h9"/><circle cx="3.4" cy="6" r=".9" fill="currentColor"/><circle cx="3.4" cy="10" r=".9" fill="currentColor"/><circle cx="3.4" cy="14" r=".9" fill="currentColor"/></svg>',
  pause: '<svg class="ico" viewBox="0 0 16 16" fill="currentColor"><rect x="4" y="3.4" width="2.6" height="9.2" rx="1.2"/><rect x="9.4" y="3.4" width="2.6" height="9.2" rx="1.2"/></svg>',
  flag: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M4 13.4V3M4 3.6h7.4l-1.6 2.4 1.6 2.4H4"/></svg>',
  cloud: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4.6 12.4a2.9 2.9 0 0 1-.3-5.8 3.7 3.7 0 0 1 7.2.9 2.5 2.5 0 0 1-.4 4.9z"/></svg>',
  cal: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><rect x="2.2" y="3.4" width="11.6" height="10.2" rx="2.4"/><path d="M2.2 6.6h11.6M5.4 2v2.4M10.6 2v2.4"/></svg>',
  trash: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M3.4 4.6h9.2M6.2 4.6V3.2h3.6v1.4M4.6 4.6l.6 8.2h5.6l.6-8.2"/></svg>',
  clock: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><circle cx="8" cy="8" r="5.8"/><path d="M8 4.8V8l2.2 1.6"/></svg>',
  fire: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8.2 2.2c.4 2.2 3 3.2 3 6.4a3.2 3.2 0 0 1-6.4 0c0-1.4.8-2.2 1.4-3 .2 1 .8 1.6 1.4 1.6.4-1.6 0-3.2.6-5z"/></svg>',
  speed: '<svg class="ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.6 11.4a5.6 5.6 0 1 1 10.8 0"/><path d="M8 11.4 10.6 7"/></svg>',
};

const TRACK = `
<svg viewBox="0 0 350 268" width="100%" height="100%" preserveAspectRatio="xMidYMid slice">
  <rect width="350" height="268" fill="#eef2ea"/>
  <path d="M-20 40 C60 10 120 60 180 40 S300 10 380 50 L380 268 L-20 268z" fill="#e4ebdf"/>
  <path d="M40 120 C90 80 160 100 200 140 S280 220 330 200 L330 268 L40 268z" fill="#d9e4d1"/>
  <path d="M120 60 C160 40 210 70 200 110 S140 150 110 120 S90 80 120 60z" fill="#fdfdfc" opacity=".7"/>
  <polyline points="96,70 232,150 296,196 258,250 190,268" fill="none" stroke="TRACKCOLOR" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="190" cy="268" r="7" fill="TRACKCOLOR" stroke="#fdfdfc" stroke-width="2.5"/>
</svg>`;

const THUMB = `
<svg viewBox="0 0 56 48" width="56" height="48">
  <rect width="56" height="48" fill="#eef2ea"/>
  <path d="M0 14 C14 6 26 20 40 12 S56 14 56 14 L56 48 L0 48z" fill="#d9e4d1"/>
  <path d="M6 27 C16 15 30 33 46 21" fill="none" stroke="TRACKCOLOR" stroke-width="2.6" stroke-linecap="round"/>
</svg>`;

function todayScreen() {
  return `
  <div class="screen">
    <div class="field"></div>
    <div class="scroll">
      <div class="head">
        <div class="title">运动</div>
        <div class="meta">11月27日 周五</div>
      </div>

      <div class="target">
        <div class="row1">
          <div class="label">${ICON.target}<span>今日目标</span></div>
          <div class="val num">3.00<span class="unit">km</span>${ICON.edit}</div>
        </div>
        <div class="bar"><i style="width:0%"></i></div>
        <div class="row2"><span>今日已跑</span><b class="num">0.00 km</b></div>
      </div>

      <div class="hero">
        <div class="ring"><div class="disc"><img src="RUNNER"></div></div>
      </div>

      <div class="stats">
        <div class="cell"><div class="k">${ICON.ruler}<span>本月里程</span></div><div class="v num">0.0<span class="unit">km</span></div></div>
        <div class="cell"><div class="k">${ICON.run}<span>本月次数</span></div><div class="v num">0<span class="unit">次</span></div></div>
        <div class="cell"><div class="k">${ICON.trend}<span>累计里程</span></div><div class="v num">0.0<span class="unit">km</span></div></div>
      </div>
    </div>

    <div class="tabbar">
      <div class="tab on"><div class="chip">${ICON.route}<div>运动</div></div></div>
      <div class="tab"><div class="chip">${ICON.list}<div>记录</div></div></div>
    </div>
  </div>`;
}

function liveScreen() {
  return `
  <div class="screen">
    <div class="field"></div>
    <div class="scroll">
      <div class="status"><span class="l"><i class="dot"></i><b>正在记录</b></span><span>11月27日</span></div>

      <div class="liveblock">
        <div class="clocklabel">已用时间</div>
        <div class="clock num-big">06:05</div>
        <div class="duo">
          <div class="m"><div class="k">距离</div><div class="v num">1.03<span class="unit">km</span></div></div>
          <div class="m"><div class="k">当前配速</div><div class="v num">4'49"<span class="unit">/km</span></div></div>
        </div>
      </div>

      <div class="map">${TRACK}<div class="tag"><i class="dot"></i>记录中</div></div>

      <div class="pace">
        <div class="k">每 500 米配速</div>
        <div class="bars">
          <i style="height:14px"></i><i style="height:18px"></i><i style="height:12px"></i>
          <i style="height:22px"></i><i style="height:16px"></i><i style="height:20px"></i>
          <i style="height:24px"></i><i style="height:26px"></i>
        </div>
      </div>

      <div class="quad">
        <div class="q"><div class="k">${ICON.ruler}<span>距离</span></div><div class="v num">1.03<span class="unit">km</span></div></div>
        <div class="q"><div class="k">${ICON.speed}<span>km/h</span></div><div class="v num">12.8</div></div>
        <div class="q"><div class="k">${ICON.clock}<span>配速</span></div><div class="v num">4'49"</div></div>
        <div class="q"><div class="k">${ICON.fire}<span>消耗</span></div><div class="v num">67</div></div>
      </div>
    </div>

    <div class="acts">
      <div class="btn ghost">${ICON.pause}暂停</div>
      <div class="btn fill">${ICON.flag}结束</div>
    </div>
  </div>`;
}

function historyScreen() {
  const days = ['', '', '', '', '', '', '1'];
  for (let d = 2; d <= 30; d++) days.push(String(d));
  const cells = days.map(d => {
    if (!d) return '<div class="d"></div>';
    const cls = d === '27' ? 'd run today' : (['6','13','20'].includes(d) ? 'd run' : 'd');
    return `<div class="${cls}">${d}</div>`;
  }).join('');

  return `
  <div class="screen">
    <div class="field"></div>
    <div class="scroll">
      <div class="head">
        <div class="title">记录</div>
        <div class="backup">${ICON.cloud}备份</div>
      </div>

      <div class="stats rec-stat" style="margin-top:18px">
        <div class="cell"><div class="k">${ICON.ruler}<span>本月里程</span></div><div class="v num">5.4<span class="unit">km</span></div></div>
        <div class="cell"><div class="k">${ICON.run}<span>跑步天数</span></div><div class="v num">1<span class="unit">天</span></div></div>
      </div>

      <div class="cal">
        <div class="calhead"><span class="l">${ICON.cal}<span>2026 年 11 月</span></span><span class="legend">有跑步的日子</span></div>
        <div class="wd"><span>一</span><span>二</span><span>三</span><span>四</span><span>五</span><span>六</span><span>日</span></div>
        <div class="days">${cells}</div>
      </div>

      <div class="sect">历史记录</div>
      <div class="rec">
        <div class="thumb">${THUMB}</div>
        <div class="mid">
          <div class="d1">11月27日 周五</div>
          <div class="d2">27:29　5'07"</div>
        </div>
        <div class="km num">5.37 km</div>
        ${ICON.trash}
      </div>
    </div>

    <div class="tabbar">
      <div class="tab"><div class="chip">${ICON.route}<div>运动</div></div></div>
      <div class="tab on"><div class="chip">${ICON.list}<div>记录</div></div></div>
    </div>
  </div>`;
}
