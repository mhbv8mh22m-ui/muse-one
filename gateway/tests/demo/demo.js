import lib, { decorate } from './demo-lib.js'; import cheerio from 'assets://js/lib/cheerio.min.js'; var jpResult = cheerio.jp({ list: [{ vod_id: 'jp1' }] }, '$..vod_id')[0]; async function init(ext) { log('demo js init ' + ext); }
async function home(filter) {
  return { class: [{ type_id: '1', type_name: '电影' }],
           list: [{ vod_id: jpResult, vod_name: decorate('JS演示') + md5X('x').slice(0, 4),
                    vod_pic: '', vod_remarks: 'HD' }] };
}
async function category(tid, pg, filter, extend) {
  return { page: Number(pg), pagecount: 1, limit: 20, total: 1,
           list: [{ vod_id: 'j1', vod_name: '分类' + tid }] };
}
async function detail(id) {
  return { list: [{ vod_id: id, vod_name: 'JS详情',
                    vod_play_from: '线路',
                    vod_play_url: '第1集$https://example.com/j.m3u8' }] };
}
async function search(wd, quick, pg) {
  return { list: [{ vod_id: 'j1', vod_name: '搜到:' + wd }] };
}
async function play(flag, id, flags) { return { parse: 0, url: id }; }
export default { init, home, category, detail, search, play };
