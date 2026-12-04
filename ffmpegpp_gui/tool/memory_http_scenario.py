#!/usr/bin/env python3
"""Drive an attached Linux Flutter Debug instance through repeatable memory scenarios.
Requires `flutter attach --no-dds --debug-url=...` for source evaluation.
Only the isolated diagnostic app configuration is changed. Raw profiles are gzipped.
"""
import argparse, gzip, json, os, re, threading, time, urllib.parse, urllib.request
from pathlib import Path

class Probe:
    def __init__(self, log, output, native_dir=None):
        self.base = re.search(r'The Dart VM service is listening on (http://\S+)', Path(log).read_text()).group(1)
        self.output = Path(output); self.output.mkdir(parents=True, exist_ok=True)
        self.vm = self.rpc('getVM'); self.pid = self.vm['pid']
        self.iso = next(i['id'] for i in self.vm['isolates'] if i['name'] == 'main')
        self.libs = {l['uri']:l['id'] for l in self.rpc('getIsolate',isolateId=self.iso)['libraries']}
        self.started = time.monotonic(); self.stop = threading.Event(); self.records = []
        self.native_dir=Path(native_dir) if native_dir else None
        self.event('connected', {'pid':self.pid,'vmVersion':self.vm['version']})
    def rpc(self, method, **params):
        params={k:str(v).lower() if isinstance(v,bool) else v for k,v in params.items()}
        with urllib.request.urlopen(self.base+method+'?'+urllib.parse.urlencode(params),timeout=60) as r: result=json.load(r)
        if 'error' in result: raise RuntimeError({'method':method,'error':result['error']})
        return result.get('result',result)
    def save(self,name,data):
        (self.output/name).write_text(json.dumps(data,indent=2,ensure_ascii=False)+'\n')
    def event(self,name,data):
        with (self.output/'operations.jsonl').open('a') as f: f.write(json.dumps({'t':round(time.monotonic()-self.started,3),'event':name,'data':data},ensure_ascii=False)+'\n')
    def ev(self,expression,lib='package:ffmpegpp_gui/app.dart',target=None):
        result=self.rpc('evaluate',isolateId=self.iso,targetId=target or self.libs[lib],expression=expression,disableBreakpoints=True)
        if result.get('type') in ('Error','@Error'): raise RuntimeError(result)
        return result
    def value(self,expression,lib='package:ffmpegpp_gui/app.dart',target=None):
        r=self.ev(expression,lib,target)
        if r.get('valueAsStringIsTruncated'): r=self.rpc('getObject',isolateId=self.iso,objectId=r['id'])
        return r.get('valueAsString',r.get('kind'))
    def cls(self,lib,name):
        classes=self.rpc('getObject',isolateId=self.iso,objectId=self.libs[lib])['classes']
        return next(c['id'] for c in classes if c['name']==name)
    def instances(self,lib,name,limit=30):
        return self.rpc('getInstances',isolateId=self.iso,objectId=self.cls(lib,name),limit=limit)
    def first(self,lib,name):
        deadline=time.monotonic()+12
        while True:
            objects=self.instances(lib,name)['instances']
            if name.endswith('State') and name!='AppState':
                for obj in objects:
                    if self.value('mounted',target=obj['id'])=='true':return obj['id']
            elif objects:return objects[0]['id']
            if time.monotonic()>deadline:raise RuntimeError('No mounted '+name)
            time.sleep(.2)
    def state(self):return self.first('package:ffmpegpp_gui/providers/app_state.dart','AppState')
    def nav(self,n):
        self.ev(f'selectNav({n})',target=self.state());self.event('nav',n)
    def wall(self,path):
        start=time.monotonic()
        self.ev('updateConfig((c)=>c..backgroundImage='+json.dumps(str(path))+')',target=self.state());self.event('wallpaper',str(path))
        self.settle();self.event('wallpaper_settled_ms',round((time.monotonic()-start)*1000))
    def settle(self):
        deadline=time.monotonic()+30;ready=0
        while time.monotonic()<deadline:
            time.sleep(.25)
            pending=int(self.value('WallpaperSnapshotCache._pending.length',lib='package:ffmpegpp_gui/services/static_file_image.dart'))
            work=int(self.value('WallpaperImportService._inFlightBytes',lib='package:ffmpegpp_gui/services/wallpaper/wallpaper_import.dart'))
            images=int(self.value('PaintingBinding.instance.imageCache.pendingImageCount'))
            if not (pending or work or images):
                ready+=1
                if ready>=2:return
            else:ready=0
        raise RuntimeError('Wallpaper admission/decode did not settle in 30 seconds')
    def background(self):
        target=self.first('package:ffmpegpp_gui/pages/settings_page.dart','_SettingsPageState')
        self.ev("_jumpToCard('background')",target=target);self.event('settings_background',None)
    def proc(self):
        d={}
        for line in Path(f'/proc/{self.pid}/smaps_rollup').read_text().splitlines()[1:]:
            k,_,v=line.partition(':')
            if v.strip():d[k]=int(v.strip().split()[0])*1024
        stat=Path(f'/proc/{self.pid}/stat').read_text().rsplit(')',1)[1].split()
        d['cpu_ticks']=int(stat[11])+int(stat[12]); d['threads']=int(stat[17]);return d
    def timeline(self):
        with (self.output/'timeline.jsonl').open('w') as f:
            while not self.stop.is_set():
                try:
                    row={'t':round(time.monotonic()-self.started,3),'proc':self.proc(),'memory':self.rpc('getMemoryUsage',isolateId=self.iso)}
                    f.write(json.dumps(row)+'\n');f.flush()
                except Exception as e:self.event('timeline_error',str(e))
                self.stop.wait(1)
    def images(self):
        rows=[]
        for lib,cls,expr in [
            ('package:flutter/src/widgets/image.dart','_ImageState','[mounted,_imageInfo?.debugLabel,_imageInfo?.image.width,_imageInfo?.image.height,_imageInfo?.sizeBytes,widget.image.toString()].toString()'),
            ('package:ffmpegpp_gui/widgets/wallpaper_background.dart','_WallpaperWindowScopeState','[mounted,_imageInfo?.debugLabel,_imageInfo?.image.width,_imageInfo?.image.height,_imageInfo?.sizeBytes].toString()'),
            ('package:ffmpegpp_gui/pages/settings_page.dart','_ThemeBackgroundSectionState','[mounted,_thumbnailSnapshot?.path].toString()')]:
            try:
                for obj in self.instances(lib,cls)['instances']:rows.append({'class':cls,'id':obj['id'],'value':self.value(expr,target=obj['id'])})
            except Exception as e:rows.append({'class':cls,'error':str(e)})
        return rows
    def mark(self,label):
        self.settle()
        before={'memory':self.rpc('getMemoryUsage',isolateId=self.iso),'proc':self.proc()}
        profile=self.rpc('getAllocationProfile',isolateId=self.iso,gc=True)
        with gzip.open(self.output/(label+'-allocation.json.gz'),'wt') as f:json.dump(profile,f)
        classes={x['class']['name']:{'instances':x['instancesCurrent'],'bytes':x['bytesCurrent']} for x in profile['members'] if x['class']['name'] in ['AppState','_SettingsPageState','_ThemeBackgroundSectionState','_PipelineEditorPageState','_AiPanelViewState','_Image','Image','ImageInfo','_NativeCodec','TextEditingController','ScrollController','FocusNode','_Timer','WallpaperFileSnapshot','WallpaperSnapshotLease','_WallpaperViewportState','_OneByteString','_TwoByteString']}
        cache=self.value('[PaintingBinding.instance.imageCache.currentSizeBytes,PaintingBinding.instance.imageCache.currentSize,PaintingBinding.instance.imageCache.liveImageCount,PaintingBinding.instance.imageCache.pendingImageCount].toString()')
        row={'label':label,'t':round(time.monotonic()-self.started,3),'beforeGc':before,'afterGc':{'memory':profile['memoryUsage'],'proc':self.proc()},'cache':cache,'classes':classes,'images':self.images(),'processMemory':self.rpc('getProcessMemoryUsage')}
        if self.native_dir:
            native=self.native_dir/f'native-{self.pid}.jsonl'
            if native.exists():row['glibc']=json.loads(native.read_text().splitlines()[-1])
        self.save(label+'.json',row);self.records.append(row);self.save('measurements.json',self.records)
        for name in ['status','smaps_rollup','smaps']:
            with gzip.open(self.output/(label+'-'+name+'.gz'),'wb') as f:f.write(Path(f'/proc/{self.pid}/{name}').read_bytes())
        print(json.dumps({'label':label,'memory':row['afterGc']['memory'],'rss':row['afterGc']['proc']['Rss'],'cache':cache,'images':row['images']},ensure_ascii=False),flush=True)
        return row
    def editor_open(self):
        lib='package:ffmpegpp_gui/pages/project_page.dart';target=self.first(lib,'ProjectPageState')
        self.ev("Navigator.of(context).push(smoothRoute(PipelineEditorPage(video: VideoFile(id: 'vm-memory-probe', filename: 'Memory probe'), onSave: (_) {})))",target=target)
        self.event('editor_open',None)
    def editor_close(self):
        target=self.first('package:ffmpegpp_gui/pages/pipeline_editor_page.dart','_PipelineEditorPageState')
        self.ev('Navigator.of(context).pop()',target=target);self.event('editor_close',None)

def main():
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--log',required=True);a.add_argument('--output',required=True);a.add_argument('--fixtures',default='/tmp/ffpp-memory-fixtures');a.add_argument('--idle-seconds',type=int,default=300);a.add_argument('--skip-ai',action='store_true');a.add_argument('--native-dir');args=a.parse_args()
    p=Probe(args.log,args.output,args.native_dir);thread=threading.Thread(target=p.timeline,daemon=True);thread.start()
    try:
        p.nav(0);p.wall('');time.sleep(1);p.mark('00-no-wallpaper')
        p.wall(Path(args.fixtures)/'wallpaper-0.png');time.sleep(2);p.mark('01-main-wallpaper')
        p.nav(3);time.sleep(1);p.mark('02-settings-general')
        p.background();time.sleep(2);p.mark('03-settings-thumbnail')
        for i in range(16):
            p.wall(Path(args.fixtures)/f'wallpaper-{i%8}.png');time.sleep(1)
            if i in (7,15):p.mark(f'04-switch-{i+1}')
        p.wall('');time.sleep(1);p.mark('05-remove-wallpaper')
        for i in range(6):
            for nav in [0,1,2,3,4]:p.nav(nav);time.sleep(.35)
        p.nav(0);time.sleep(1);p.mark('06-navigation-30')
        for i in range(6):
            p.nav(3);time.sleep(.4);p.background();time.sleep(.5);p.nav(0);time.sleep(.25);p.nav(2);time.sleep(.25)
        p.nav(0);time.sleep(1);p.mark('07-settings-evicted')
        for i in range(6):
            p.editor_open();time.sleep(.65);p.editor_close();time.sleep(.65)
        time.sleep(1);p.mark('08-editors-6')
        if not args.skip_ai:
            p.editor_open();time.sleep(1);e=p.first('package:ffmpegpp_gui/pages/pipeline_editor_page.dart','_PipelineEditorPageState')
            p.ev('setState(() { _aiPanelCreated = true; _aiDrawerOpen = true; })',target=e);time.sleep(1)
            p.ev("_aiPanelApi!.importMessages([{'role':'user','content':'vm-retaining-probe' + ('x' * 65536)}])",target=e);time.sleep(.5);p.mark('09-ai-inline')
            p.ev('_openExternalPanel(DetachedPanel.ai)',target=e);p.event('ai_detach',None);time.sleep(3);p.mark('10-ai-detached')
            aistates=p.instances('package:ffmpegpp_gui/pages/pipeline_editor_page.dart','_AiPanelViewState')['instances']
            for i,obj in enumerate(aistates):
                p.save(f'ai-retaining-{i}.json',{'state':p.value('[mounted,_messages.length].toString()',target=obj['id']),'path':p.rpc('getRetainingPath',isolateId=p.iso,targetId=obj['id'],limit=20)})
            p.ev('_dockExternalPanel(DetachedPanel.ai)',target=e);time.sleep(2);p.mark('11-ai-docked');p.editor_close();time.sleep(1);p.mark('12-editor-closed')
        p.event('idle_start',args.idle_seconds)
        remaining=args.idle_seconds
        while remaining>0:
            interval=min(60,remaining);time.sleep(interval);remaining-=interval;p.mark(f'13-idle-{args.idle_seconds-remaining}')
        p.save('result.json',{'success':True,'durationSeconds':time.monotonic()-p.started,'pid':p.pid,'scenarioVersion':1})
    except Exception as e:
        p.event('failure',str(e));p.save('result.json',{'success':False,'error':str(e)});raise
    finally:p.stop.set();thread.join(timeout=5)

if __name__=='__main__':main()
