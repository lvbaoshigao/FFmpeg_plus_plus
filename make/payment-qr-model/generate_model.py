#!/usr/bin/env python3
"""Build the double-sided FFmpeg++ payment plaque. Requires Pillow.

Run from any directory: python3 make/payment-qr-model/generate_model.py
Coordinates and dimensions are in metres; front = +Z, up = +Y.
The QR pixels are cropped from the project originals, never regenerated.
"""
from __future__ import annotations
import hashlib
import json
import math
from pathlib import Path
import struct
from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent
ROOT = OUT.parents[1]
FONT_DIR = Path('/usr/share/fonts/opentype/noto')
LATIN_DIR = Path('/usr/share/fonts/truetype/dejavu')
W, H, R, DEPTH = .094, .139, .009, .004
PANEL_W, PANEL_H, PANEL_R = .090, .135, .007
TEX_W, TEX_H = 1024, 1536
SOURCES = {
    'wechat': {'path': 'android/app/src/main/assets/about/wechat-pay.png', 'box': (365, 405, 853, 893), 'margin': 60, 'color': '#08b965', 'name': '微信支付', 'english': 'WeChat Pay', 'instruction': '打开微信扫一扫'},
    'alipay': {'path': 'android/app/src/main/assets/about/alipay.jpg', 'box': (229, 656, 941, 1368), 'margin': 80, 'color': '#1677ff', 'name': '支付宝', 'english': 'Alipay', 'instruction': '打开支付宝扫一扫'},
}

def font(size, bold=False, latin=False):
    name = LATIN_DIR / ('DejaVuSans-Bold.ttf' if bold else 'DejaVuSans.ttf') if latin else FONT_DIR / ('NotoSansCJK-Bold.ttc' if bold else 'NotoSansCJK-Regular.ttc')
    if not name.exists():
        raise FileNotFoundError(f'Font missing: {name}. Update FONT_DIR / LATIN_DIR to local Noto CJK / DejaVu fonts.')
    return ImageFont.truetype(str(name), size, index=2 if not latin else 0)

def make_texture(key, spec):
    original = Image.open(ROOT / spec['path']).convert('RGB')
    qr = original.crop(spec['box'])
    margin = spec['margin']
    quiet = Image.new('RGB', (qr.width + margin * 2, qr.height + margin * 2), 'white')
    quiet.paste(qr, (margin, margin))
    panel = Image.new('RGB', (TEX_W, TEX_H), 'white')
    d = ImageDraw.Draw(panel)
    d.text((512, 116), 'FFmpeg++', font=font(65, bold=True, latin=True), fill='#293137', anchor='mm')
    d.text((512, 190), '感谢支持开源创作', font=font(27), fill='#68747b', anchor='mm')
    d.line((94, 250, 930, 250), fill='#e7ebed', width=2)
    label_font = font(51, bold=True)
    label_width = d.textlength(spec['name'], font=label_font)
    left = int((TEX_W - label_width - 88) / 2)
    if key == 'wechat':
        icon = original.crop((277, 1361, 430, 1499)).resize((74, 67), Image.Resampling.LANCZOS)
    else:
        icon = original.crop((336, 69, 486, 219)).resize((68, 68), Image.Resampling.LANCZOS)
    panel.paste(icon, (left, 303))
    d.text((left + 88, 335), spec['name'], font=label_font, fill='#283138', anchor='lm')
    d.text((512, 401), spec['english'], font=font(27, latin=True), fill='#647179', anchor='mm')
    panel.paste(quiet.resize((824, 824), Image.Resampling.NEAREST), (100, 443))
    d.text((512, 1323), spec['instruction'], font=font(35), fill='#344149', anchor='mm')
    d.text((512, 1427), '支持 FFmpeg++ 持续开发', font=font(25), fill='#69767d', anchor='mm')
    d.rounded_rectangle((480, 1481, 544, 1487), radius=3, fill=spec['color'])
    path = OUT / 'textures' / f'{key}.png'
    path.parent.mkdir(parents=True, exist_ok=True)
    panel.save(path, optimize=True, compress_level=9)
    return path.read_bytes()

def perimeter(w, h, radius):
    points = []
    for cx, cy, start in [(w/2-radius, h/2-radius, 0), (-w/2+radius, h/2-radius, 90), (-w/2+radius, -h/2+radius, 180), (w/2-radius, -h/2+radius, 270)]:
        for step in range(17):
            a = math.radians(start + 90 * step / 16)
            points.append((cx + radius * math.cos(a), cy + radius * math.sin(a), math.cos(a), math.sin(a)))
    return points

def body_mesh():
    # A continuous, smooth, rolled silver edge with a shallow recessed face.
    profile = [(-.00170,.00215),(-.00200,.00160),(-.00200,.00065),(-.00194,.00042),(-.00180,.00020),(-.00155,.00004),(-.00125,0),(.00125,0),(.00155,.00004),(.00180,.00020),(.00194,.00042),(.00200,.00065),(.00200,.00160),(.00170,.00215)]
    pos, normals, idx = [], [], []
    n = len(perimeter(W,H,R))
    for k, (z, inset) in enumerate(profile):
        before, after = profile[max(0,k-1)], profile[min(len(profile)-1,k+1)]
        radial, nz = after[0]-before[0], after[1]-before[1]
        length = math.hypot(radial,nz)
        for x,y,nx,ny in perimeter(W-2*inset,H-2*inset,R-inset):
            pos.extend((x,y,z))
            normals.extend((nx*radial/length, ny*radial/length, nz/length))
    for k in range(len(profile)-1):
        for i in range(n):
            a, b, c, e = k*n+i, k*n+(i+1)%n, (k+1)*n+i, (k+1)*n+(i+1)%n
            idx.extend((a,b,c,b,e,c))
    for z, inset, sign in [(profile[0][0],profile[0][1],-1),(profile[-1][0],profile[-1][1],1)]:
        center = len(pos)//3
        pos.extend((0,0,z)); normals.extend((0,0,sign))
        for x,y,_,_ in perimeter(W-2*inset,H-2*inset,R-inset):
            pos.extend((x,y,z)); normals.extend((0,0,sign))
        for i in range(n):
            a,b = center+1+i, center+1+(i+1)%n
            idx.extend((center,a,b) if sign>0 else (center,b,a))
    return pos,normals,None,idx

def panel_mesh():
    points = perimeter(PANEL_W,PANEL_H,PANEL_R)
    pos, normals, uv, idx = [0,0,0], [0,0,1], [.5,.5], []
    for x,y,_,_ in points:
        pos.extend((x,y,0)); normals.extend((0,0,1)); uv.extend((x/PANEL_W+.5,.5-y/PANEL_H))
    for i in range(len(points)):
        idx.extend((0,i+1,(i+1)%len(points)+1))
    return pos,normals,uv,idx

def build():
    textures = [make_texture(k,s) for k,s in SOURCES.items()]
    blob = bytearray()
    views, accessors, meshes = [], [], []
    def add_bytes(data, target=None):
        while len(blob)%4: blob.append(0)
        view = {'buffer':0,'byteOffset':len(blob),'byteLength':len(data)}
        if target: view['target']=target
        index = len(views); views.append(view); blob.extend(data)
        return index
    def attribute(values, size, index=False):
        data = struct.pack('<'+('H' if index else 'f')*len(values), *values)
        view = add_bytes(data,34963 if index else 34962)
        acc = {'bufferView':view,'componentType':5123 if index else 5126,'count':len(values)//size,'type':{1:'SCALAR',2:'VEC2',3:'VEC3'}[size]}
        if not index and size==3:
            acc['min']=[min(values[j::size]) for j in range(size)]
            acc['max']=[max(values[j::size]) for j in range(size)]
        out=len(accessors); accessors.append(acc); return out
    def add_mesh(name, data, mat):
        pos,normals,uv,indices=data
        attrs={'POSITION':attribute(pos,3),'NORMAL':attribute(normals,3)}
        if uv: attrs['TEXCOORD_0']=attribute(uv,2)
        meshes.append({'name':name,'primitives':[{'attributes':attrs,'indices':attribute(indices,1,True),'material':mat}]})
        return len(meshes)-1
    frame = add_mesh('Rolled silver frame',body_mesh(),0)
    front = add_mesh('WeChat front face',panel_mesh(),1)
    back = add_mesh('Alipay back face',panel_mesh(),2)
    image_views = [add_bytes(data) for data in textures]
    source_hashes = {k:hashlib.sha256((ROOT/s['path']).read_bytes()).hexdigest() for k,s in SOURCES.items()}
    gltf = {
        'asset':{'version':'2.0','generator':'FFmpeg++ double-sided payment plaque / generate_model.py','copyright':'Payment artwork belongs to its original owner; Three.js is used only in the separate viewer.'},
        'scene':0,'scenes':[{'name':'FFmpeg++ Payment Plaque','nodes':[0]}],
        'nodes':[{'name':'FFmpeg++ payment plaque','children':[1,2,3],'extras':{'dimensionsMm':[94,139,4],'front':'+Z = WeChat Pay','back':'-Z = Alipay','units':'metres'}},{'name':'Silver frame','mesh':frame},{'name':'WeChat Pay / front','mesh':front,'translation':[0,0,.001715]},{'name':'Alipay / back','mesh':back,'translation':[0,0,-.001715],'rotation':[0,1,0,0]}],
        'extensionsUsed':['KHR_materials_unlit'],
        'materials':[{'name':'Satin silver','pbrMetallicRoughness':{'baseColorFactor':[.78,.82,.87,1],'metallicFactor':1,'roughnessFactor':.26}},{'name':'Matte print / WeChat','pbrMetallicRoughness':{'baseColorTexture':{'index':0},'metallicFactor':0,'roughnessFactor':.92},'extensions':{'KHR_materials_unlit':{}}},{'name':'Matte print / Alipay','pbrMetallicRoughness':{'baseColorTexture':{'index':1},'metallicFactor':0,'roughnessFactor':.92},'extensions':{'KHR_materials_unlit':{}}}],
        'meshes':meshes,'accessors':accessors,'bufferViews':views,
        'buffers':[{'byteLength':len(blob)}],
        'samplers':[{'magFilter':9729,'minFilter':9987,'wrapS':33071,'wrapT':33071}],
        'textures':[{'sampler':0,'source':0},{'sampler':0,'source':1}],
        'images':[{'name':key,'bufferView':view,'mimeType':'image/png'} for key,view in zip(SOURCES,image_views)],
        'extras':{'sourceImages':{k:s['path'] for k,s in SOURCES.items()},'sourceSha256':source_hashes,'notes':'Embedded lossless textures. No external URLs, animation, lights or ground mesh. Add environment lighting in the host application.'},
    }
    json_chunk=json.dumps(gltf,ensure_ascii=False,separators=(',',':')).encode()
    json_chunk+=b' '*((-len(json_chunk))%4)
    blob+=b'\0'*((-len(blob))%4)
    total=12+8+len(json_chunk)+8+len(blob)
    glb=struct.pack('<4sII',b'glTF',2,total)+struct.pack('<I4s',len(json_chunk),b'JSON')+json_chunk+struct.pack('<I4s',len(blob),b'BIN\0')+blob
    (OUT/'payment-qr.glb').write_bytes(glb)
    triangles=sum(accessors[m['primitives'][0]['indices']]['count']//3 for m in meshes)
    stats={'dimensionsMm':[94,139,4],'frameRadiusMm':9,'frameWidthMm':2,'triangles':triangles,'meshes':len(meshes),'materials':len(gltf['materials']),'textures':2,'textureSize':[TEX_W,TEX_H],'glbBytes':len(glb),'sourceImageSha256':source_hashes}
    (OUT/'model-info.json').write_text(json.dumps(stats,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(stats,ensure_ascii=False,indent=2))

if __name__=='__main__':
    build()
