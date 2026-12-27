# coding=utf-8
"""CatVod python spider 离线探针（M8 sidecar 协议验证）。"""
from base.spider import Spider as BaseSpider


class Spider(BaseSpider):
    def homeContent(self, filter):
        return {
            "class": [{"type_id": "1", "type_name": "probe"}],
            "list": [{"vod_id": 8, "vod_name": "probe-home", "vod_pic": "", "vod_remarks": ""}],
        }

    def searchContent(self, key, quick, pg="1"):
        return {
            "list": [
                {
                    "vod_id": 9,
                    "vod_name": "probe-" + key,
                    "vod_pic": "",
                    "vod_remarks": "",
                    "vod_play_from": "线路",
                    "vod_play_url": "第1集$http://a/1.m3u8",
                }
            ]
        }

    def detailContent(self, ids):
        return {
            "list": [
                {
                    "vod_id": 9,
                    "vod_name": "probe-detail",
                    "vod_content": "probe",
                    "vod_play_from": "线路",
                    "vod_play_url": "第1集$http://a/1.m3u8",
                }
            ]
        }

    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "url": id, "headers": {}}
