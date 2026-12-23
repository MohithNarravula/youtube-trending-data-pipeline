import { useEffect, useMemo, useState } from 'react';
import { getDashboard } from './api';

const compact = new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 1 });
const whole = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 });
const n = (value) => Number(value || 0);
const fmt = (value) => compact.format(n(value));
const pct = (value) => `${n(value).toFixed(1)}%`;
const field = (row, ...names) => names.map((name) => row?.[name]).find((value) => value !== undefined && value !== null);

function Metric({ label, value, accent, note }) {
  return <article className="metric-card"><span className={`metric-icon ${accent}`} /><p>{label}</p><strong>{value}</strong>{note && <small>{note}</small>}</article>;
}

function SectionTitle({ eyebrow, title, copy }) {
  return <header className="section-title"><div><p className="eyebrow">{eyebrow}</p><h2>{title}</h2>{copy && <p className="section-copy">{copy}</p>}</div></header>;
}

function HorizontalBars({ rows, label, value, color = 'violet', suffix = '' }) {
  const max = Math.max(...rows.map((row) => n(value(row))), 1);
  return <div className="horizontal-bars">{rows.map((row, index) => <div className="bar-row" key={`${label(row)}-${index}`}>
    <span className="rank-number">{String(index + 1).padStart(2, '0')}</span><div><div className="bar-label"><b>{label(row)}</b><span>{suffix === '%' ? pct(value(row)) : `${fmt(value(row))}${suffix}`}</span></div><i className="bar-track"><em className={color} style={{ width: `${Math.max(2, n(value(row)) / max * 100)}%` }} /></i></div>
  </div>)}</div>;
}

function SparkLine({ rows }) {
  const points = [...rows].sort((a, b) => String(field(a, 'trending_date', 'date') || '').localeCompare(String(field(b, 'trending_date', 'date') || ''))).slice(-18);
  const max = Math.max(...points.map((row) => n(field(row, 'total_views', 'views'))), 1);
  const coords = points.map((row, index) => `${(index / Math.max(points.length - 1, 1)) * 100},${94 - (n(field(row, 'total_views', 'views')) / max * 78)}`).join(' ');
  const first = n(field(points[0], 'total_views', 'views')); const latest = n(field(points.at(-1), 'total_views', 'views'));
  const change = first ? (latest - first) / first * 100 : 0;
  const displayDate = (row) => {
    const raw = String(field(row, 'trending_date', 'date') || ''); const parsed = new Date(`${raw.slice(0, 10)}T00:00:00Z`);
    return Number.isNaN(parsed.valueOf()) ? raw : new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' }).format(parsed);
  };
  return <div className="trend-wrap"><div className="trend-stat"><span>Latest day</span><b>{fmt(latest)}</b><em className={change >= 0 ? 'positive' : 'negative'}>{change >= 0 ? '↑' : '↓'} {Math.abs(change).toFixed(1)}% across this period</em></div><div className="line-chart"><svg viewBox="0 0 100 100" preserveAspectRatio="none"><defs><linearGradient id="fill" x1="0" x2="0" y1="0" y2="1"><stop stopColor="#8b72ed" stopOpacity=".35" /><stop offset="1" stopColor="#8b72ed" stopOpacity="0" /></linearGradient></defs><polygon points={`0,100 ${coords} 100,100`} fill="url(#fill)" /><polyline points={coords} fill="none" stroke="#8065e6" strokeWidth="2.5" vectorEffect="non-scaling-stroke" /></svg><div className="chart-axis"><span>{displayDate(points[0])}</span><span>{displayDate(points.at(-1))}</span></div></div></div>;
}

function Donut({ rows }) {
  const top = rows.slice(0, 5); const total = top.reduce((sum, row) => sum + n(field(row, 'total_views', 'views')), 0) || 1;
  const colors = ['#8065e6', '#efa948', '#5b9fea', '#55ca91', '#ef6d77']; let at = 0;
  const stops = top.map((row, index) => { const start = at; at += n(field(row, 'total_views', 'views')) / total * 100; return `${colors[index]} ${start}% ${at}%`; }).join(', ');
  return <div className="donut-wrap"><div className="donut" style={{ background: `conic-gradient(${stops || '#e9eaf1 0 100%'})` }}><span>Top<br /><b>{top.length}</b></span></div><div className="legend">{top.map((row, index) => <p key={`${field(row, 'name', 'category_name')}-${index}`}><i style={{ background: colors[index] }} />{field(row, 'name', 'category_name', 'category') || 'Unknown'}<b>{pct(n(field(row, 'total_views', 'views')) / total * 100)}</b></p>)}</div></div>;
}

function OpportunityVideos({ rows }) {
  const videos = [...rows].sort((a, b) => n(field(b, 'high_potential_score', 'engagement_rate')) - n(field(a, 'high_potential_score', 'engagement_rate'))).slice(0, 5);
  const maxEngagement = Math.max(...videos.map((row) => n(field(row, 'engagement_rate', 'avg_engagement_rate'))), 1);
  return <div className="opportunity-videos">{videos.map((row, index) => {
    const engagement = n(field(row, 'engagement_rate', 'avg_engagement_rate'));
    return <article className="video-signal" key={`${field(row, 'video_id', 'title')}-${index}`}>
      <span className="video-rank">{String(index + 1).padStart(2, '0')}</span><div className="video-main"><b>{field(row, 'title', 'video_title') || 'Trending video'}</b><small>{field(row, 'channel_title', 'channel_name') || 'YouTube channel'} · {field(row, 'category_name', 'category') || 'Category'}</small><i><em style={{ width: `${Math.max(8, engagement / maxEngagement * 100)}%` }} /></i></div><div className="video-metric"><b>{pct(engagement)}</b><span>engagement</span></div><div className="video-metric"><b>{fmt(field(row, 'views', 'total_views'))}</b><span>views</span></div>
    </article>;
  })}</div>;
}

function recommendationExplanation(title = '') {
  if (title.startsWith('Prioritize')) return 'This is an opportunity signal: the category combines strong audience engagement with fewer trending videos than the largest, most competitive categories.';
  if (title.includes('view volume')) return 'This identifies where the largest observed audience attention is concentrated. It is a reach signal, not a guarantee of future performance.';
  if (title.includes('discussion')) return 'This compares comments relative to views. A high value means viewers are more likely to respond and discuss the content.';
  if (title.includes('across markets')) return 'This counts the distinct regional trending datasets where the channel appears. It is a cross-market consistency signal.';
  return 'This recommendation is calculated from the observed Gold-layer views, engagement, comments, and repeat-trending metrics.';
}

function RecommendationCards({ rows, onSelect }) {
  return <div className="recommendation-grid">{rows.slice(0, 4).map((row, index) => {
    const title = field(row, 'title', 'recommendation_type', 'headline') || 'Data-backed opportunity';
    const evidence = field(row, 'evidence', 'reason', 'metric') || 'Gold analytics signal';
    const numberMatch = String(evidence).match(/[\d,.]+%?/);
    return <button className="recommendation-card" onClick={() => onSelect({ ...row, title, evidence })} key={index}><span>0{index + 1}</span><h3>{title}</h3><p>{field(row, 'message', 'recommendation', 'insight', 'description') || 'This recommendation will appear after the next Gold summary run.'}</p><div className="evidence"><b>{numberMatch?.[0] || 'Signal'}</b><small>{evidence.replace(numberMatch?.[0] || '', '').replace(/^[:·\s]+/, '') || 'Observed metric'}</small></div><em>Open explanation →</em></button>;
  })}</div>;
}

function RecommendationModal({ item, onClose }) {
  if (!item) return null;
  return <div className="recommendation-modal" role="dialog" aria-modal="true" aria-label="Recommendation details" onClick={onClose}><article onClick={(event) => event.stopPropagation()}><button className="close-modal" onClick={onClose} aria-label="Close recommendation">×</button><p className="eyebrow">Decision explanation</p><h2>{item.title}</h2><div className="modal-evidence">{item.evidence}</div><h3>What this is telling you</h3><p>{recommendationExplanation(item.title)}</p><h3>Suggested next step</h3><p>{item.message}</p><small>Based on observed historical trending data. Treat this as a prioritization signal and validate it with new content experiments.</small></article></div>;
}

function legacySections(data) {
  return {
    executive_overview: { data: [{ ...data.metrics }] },
    daily_trends: { data: data.trend || [] },
    regional_intelligence: { data: [] },
    content_strategy: { data: data.top_categories || [] },
    channel_intelligence: { data: data.top_channels || [] },
    popularity_drivers: { data: [] },
    recommendations: { data: (data.insights || []).map((message) => ({ message })) },
  };
}

export default function App() {
  const [data, setData] = useState(null); const [error, setError] = useState(''); const [loading, setLoading] = useState(true);
  const [selectedRecommendation, setSelectedRecommendation] = useState(null);
  useEffect(() => { getDashboard(30).then(setData).catch((err) => setError(err.message)).finally(() => setLoading(false)); }, []);
  const sections = useMemo(() => data?.sections || legacySections(data || {}), [data]);
  const overview = sections.executive_overview?.data?.[0] || {}; const daily = sections.daily_trends?.data || [];
  const regional = sections.regional_intelligence?.data || []; const strategy = sections.content_strategy?.data || [];
  const channels = sections.channel_intelligence?.data || []; const drivers = sections.popularity_drivers?.data || [];
  const recommendations = sections.recommendations?.data || [];
  const [region, setRegion] = useState('All');
  const byRegion = (rows) => {
    if (region === 'All') return rows;
    if (!rows.some((row) => field(row, 'region'))) return [];
    return rows.filter((row) => String(field(row, 'region')).toUpperCase() === region);
  };
  const regions = ['All', ...Array.from(new Set(regional.map((row) => String(field(row, 'region') || '').toUpperCase()).filter(Boolean)))];
  const selectedRegionalOverview = region === 'All' ? overview : regional.find((row) => String(field(row, 'region')).toUpperCase() === region) || {};
  const trendRows = useMemo(() => {
    const selected = byRegion(daily);
    if (region !== 'All' || !selected.some((row) => field(row, 'region'))) return selected;
    return Object.values(selected.reduce((result, row) => {
      const date = String(field(row, 'trending_date', 'date') || '');
      result[date] ||= { trending_date: date, total_views: 0, trending_videos: 0 };
      result[date].total_views += n(field(row, 'total_views', 'views'));
      result[date].trending_videos += n(field(row, 'trending_videos', 'video_count'));
      return result;
    }, {}));
  }, [daily, region]);

  return <main><nav><div className="brand"><span className="play">▶</span><span>YouTube <b>intelligence</b></span></div><div className="live">{data?.generated_at ? `Gold snapshot: ${new Date(data.generated_at).toLocaleString()}` : 'Gold snapshot not available'}</div></nav>
    <section className="hero"><div><h1>Turn trending signals<br />into <em>better decisions.</em></h1></div></section>
    {error ? <section className="error"><b>Data connection needs attention.</b><span>{error}</span></section> : loading ? <section className="loading"><span />Reading your Gold analytics layer…</section> : data?.state === 'NOT_DEPLOYED_OR_EMPTY' ? <section className="dashboard-section panel"><h2>No analytics available yet</h2><p>Deploy the pipeline and run it to create the first Gold snapshot.</p></section> : <>
      <section className="market-control"><span>Market</span><div className="region-filter">{regions.map((item) => <button className={item === region ? 'selected' : ''} onClick={() => setRegion(item)} key={item}>{item}</button>)}</div></section>
      <section className="dashboard-section"><SectionTitle eyebrow="01 · Executive overview" title={region === 'All' ? 'What is winning attention?' : `What is winning attention in ${region}?`} /><section className="metrics"><Metric label="Trending videos" value={whole.format(field(selectedRegionalOverview, 'trending_videos', 'total_videos'))} accent="red" /><Metric label="Total views" value={fmt(field(selectedRegionalOverview, 'total_views', 'views'))} accent="purple" /><Metric label="Total likes" value={fmt(field(selectedRegionalOverview, 'total_likes', 'likes'))} accent="orange" /><Metric label="Average engagement" value={pct(field(selectedRegionalOverview, 'avg_engagement_rate', 'engagement_rate'))} accent="blue" /><Metric label="Covered regions" value={whole.format(region === 'All' ? field(overview, 'regions_covered') : 1)} accent="green" /></section></section>
      <section className="dashboard-section grid-2"><article className="panel"><SectionTitle eyebrow="Audience momentum" title="Trending views over time" />{trendRows.length ? <SparkLine rows={trendRows} /> : <p className="empty">Daily trend JSON will appear after the upgraded Glue job runs.</p>}</article><article className="panel"><SectionTitle eyebrow="Category share" title="Where attention concentrates" />{byRegion(strategy).length ? <Donut rows={byRegion(strategy)} /> : <p className="empty">Category strategy JSON will appear after the upgraded Glue job runs.</p>}</article></section>
      <section className="dashboard-section"><SectionTitle eyebrow="02 · Regional intelligence" title="Market performance" /><div className="grid-2"><article className="panel"><h3>Views by market</h3>{regional.length ? <HorizontalBars rows={regional} label={(row) => field(row, 'region') || 'Unknown'} value={(row) => field(row, 'total_views', 'views')} color="blue" /> : <p className="empty">Regional comparison JSON will appear after the upgraded Glue job runs.</p>}</article><article className="panel"><h3>Top categories in {region === 'All' ? 'all markets' : region}</h3>{strategy.length ? <HorizontalBars rows={byRegion(strategy).slice(0, 6)} label={(row) => field(row, 'category_name', 'name', 'category') || 'Unknown'} value={(row) => field(row, 'total_views', 'views')} color="orange" /> : <p className="empty">No category rows available.</p>}</article></div></section>
      <section className="dashboard-section"><SectionTitle eyebrow="03 · Content strategy" title="Find the opportunities, not just the largest categories" copy="High engagement with comparatively lower competition is a useful opportunity signal—not a forecast." /><div className="grid-2"><article className="panel"><h3>High-engagement categories</h3>{strategy.length ? <HorizontalBars rows={[...byRegion(strategy)].sort((a, b) => n(field(b, 'avg_engagement_rate', 'engagement_rate')) - n(field(a, 'avg_engagement_rate', 'engagement_rate'))).slice(0, 6)} label={(row) => field(row, 'category_name', 'name') || 'Unknown'} value={(row) => field(row, 'avg_engagement_rate', 'engagement_rate')} color="green" suffix="%" /> : <p className="empty">No category strategy rows available.</p>}</article><article className="panel opportunity"><h3>How to read the signal</h3><p><b>High potential</b> means a video or category earns above-average engagement relative to its current view volume.</p><p><b>Lower competition</b> means fewer trending videos than the largest categories—not lower quality.</p><p><b>Action</b> is to test formats in the selected region, then measure the next snapshot.</p></article></div></section>
      <section className="dashboard-section"><SectionTitle eyebrow="04 · Channel intelligence" title="Who consistently earns attention?" copy="Compare channel reach, repeat trending appearances, and engagement instead of using views alone." /><div className="grid-2"><article className="panel"><h3>Channels leading attention</h3>{channels.length ? <HorizontalBars rows={byRegion(channels).slice(0, 8)} label={(row) => field(row, 'channel_title', 'name') || 'Unknown'} value={(row) => field(row, 'total_views', 'views')} /> : <p className="empty">Channel intelligence JSON will appear after the upgraded Glue job runs.</p>}</article><article className="panel"><h3>High-potential video signals</h3>{drivers.length ? <OpportunityVideos rows={byRegion(drivers)} /> : <p className="empty">Video-driver JSON will appear after the upgraded Glue job runs.</p>}</article></div></section>
      <section className="dashboard-section"><SectionTitle eyebrow="05 · Customer recommendations" title="What should the customer do next?" copy="These are decision signals from historical trending data. Select any card to see the metric, what it means, and the suggested action." />{recommendations.length ? <RecommendationCards rows={byRegion(recommendations)} onSelect={setSelectedRecommendation} /> : <p className="empty panel">Recommendation JSON will appear after the upgraded Glue job runs.</p>}</section>
      <RecommendationModal item={selectedRecommendation} onClose={() => setSelectedRecommendation(null)} />
    </>}</main>;
}
