"""Run a bridge compiled with -D BRIDGE_TEST against temporary drafts. No serial or GUI."""
import base64,json,os,subprocess,sys,tempfile,uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from xml.etree import ElementTree as ET

def exercise(binary,folder):
    env=dict(os.environ,LUOBI_TEST_INBOX=str(folder))
    proc=subprocess.Popen([binary,"--mcp"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env)
    count=0
    def send(data):
        proc.stdin.write(json.dumps(data,ensure_ascii=False).encode()+b"\n");proc.stdin.flush()
    def request(method,params=None,fail=False):
        nonlocal count
        count+=1
        send({"jsonrpc":"2.0","method":method,"params":params or {},"id":count})
        r=json.loads(proc.stdout.readline())
        assert r["id"]==count and r["jsonrpc"]=="2.0"
        key="error" if fail else "result"
        assert key in r,r
        return r[key]
    def call(tool,fail=False,img=False,**args):
        r=request("tools/call",{"name":"luobi_"+tool,"arguments":args})
        assert r["isError"]==fail,(tool,args,str(r)[:650])
        if fail:return r["content"][0]["text"]
        obj=json.loads(r["content"][0]["text"])
        if not img:return obj
        payload=r["content"][1]
        assert payload["type"]=="image" and payload["mimeType"]=="image/png"
        raw=base64.b64decode(payload["data"],validate=True)
        assert raw.startswith(b"\x89PNG") and len(raw)>2000
        return obj,raw
    def cli(tool,fail=False,**args):
        r=subprocess.run([binary,"--cli",tool],input=json.dumps(args).encode(),env=env,capture_output=True,timeout=20)
        assert r.returncode==(1 if fail else 0),(r.stdout[:500],r.stderr[:500])
        return json.loads(r.stdout)
    try:
        proc.stdin.write(b"not-json\n");proc.stdin.flush()
        assert json.loads(proc.stdout.readline())["error"]["code"]==-32700
        assert request("initialize",{"protocolVersion":"2025-06-18"})["protocolVersion"]=="2025-06-18"
        send({"jsonrpc":"2.0","method":"notifications/initialized"})
        assert request("ping")=={}
        tools={x["name"]:x for x in request("tools/list")["tools"]}
        assert set(tools)=={"luobi_"+k for k in ["current","focus","templates","compose","preview","preflight","open","export"]}
        compose=tools["luobi_compose"]["inputSchema"]["properties"]
        elements=compose["pages"]["items"]["properties"]["elements"]["items"]
        for schema in [elements,compose["fields"]["items"]]:
            graph=schema["properties"]["graph"]["properties"]
            assert graph["printed_axes"]["type"]=="boolean"
            assert all(graph[k]["minItems"]==graph[k]["maxItems"]==2 for k in ["x_range","y_range"])
        actions={"page","replay","undo","redo","fit","zoom","ink","original","compare","first_ink","inspect","apply"}
        assert set(tools["luobi_focus"]["inputSchema"]["properties"]["action"]["enum"])==actions
        assert tools["luobi_current"]["annotations"]["readOnlyHint"] and not tools["luobi_focus"]["annotations"]["readOnlyHint"]
        assert request("tools/call",{"name":"luobi_start_machine","arguments":{}},fail=True)["code"]==-32602
        assert request("unknown",fail=True)["code"]==-32601
        print("PASS initialize, notifications, ping, list, invalid JSON, unknown tool")
        live=call("current")
        sid=live["draft_id"]
        assert live=={"draft_id":sid,"page":1,"available":True,"connected":False} and str(uuid.UUID(sid)).upper()==sid
        assert call("current")==live and call("current",fail=True,path="/tmp/no")
        assert cli("current")["available"]
        def draft(key):
            return folder/(key+".luobi")
        def private(obj):
            text=json.dumps(obj,ensure_ascii=False)
            for item in ["custom","personal","forms","alternatives","adjustment","output","glyphs","background","paths","hand","path"]:
                assert '"'+item+'":' not in text,(item,text[:160])
            assert "private-fixture.png" not in text and "0.20101" not in text and "0.40404" not in text
        original_bytes=draft(sid).read_bytes()
        src=json.loads(original_bytes)
        assert src["pages"][1]["background"] and src["custom"]["测"] and src["pages"][0]["personal"]["甲"]
        desc=call("templates",draft_id=sid)
        first,second=desc["pages"]
        sig=second["fields"][0]["signature"]
        assert len(sig)==64 and sig==cli("templates",draft_id=sid)["pages"][1]["fields"][0]["signature"]
        assert first["format"]["ai_available"]=="丁十" and first["format"]["ai_picks"]==[{"char":"十","choice":"joined"}]
        assert first["format"]["pen_rhythm"] is False and "隐" not in str(desc)
        for obj in [live,desc,call("preflight",draft_id=sid),call("preview",draft_id=sid,img=True,max_edge=500)[0]]:
            private(obj)
        for action in actions-{"apply"}:
            args={"draft_id":sid.lower(),"page":2,"action":action}
            if action=="zoom":args["zoom"]=1.75
            res=call("focus",**args)
            assert res["draft_id"]==sid and res["action"]==action and res["page"]==2
            if action=="zoom":assert res["zoom"]==1.75
            if action=="inspect":assert res["report"]["pages"][0]["page"]==2 and res["report"]["hardware_tested"] is False
            private(res)
        for z in (0.5,4):
            assert cli("focus",draft_id=sid,action="zoom",zoom=z)["zoom"]==z
        invalid_focus=[{},{"action":"zoom"},{"action":"fit","zoom":1},{"action":"page","page":True},
                       {"action":"apply"},{"action":"apply","target_id":sid},{"action":"inspect","target_id":sid},
                       {"action":"apply","target_id":"/tmp/a"},{"action":"undo","page":0},{"action":"page","page":3},
                       {"action":"apply","target_id":str(uuid.uuid4())},{"action":"inspect","path":"/tmp"},
                       {"action":"inspect","program":"G0 X10"},{"action":"fit","draft_id":"../"},
                       {"action":"page","draft_id":str(uuid.uuid4())}]
        invalid_focus += [{"action":"zoom","zoom":v} for v in (0.4999,4.01,"2",True,None)]
        invalid_focus += [{"action":action} for action in ("start","move","connect","jog","serial","write","send","stop","run","open","command")]
        for invalid in invalid_focus:
            assert call("focus",fail=True,**dict({"draft_id":sid},**invalid))
        assert cli("focus",fail=True,draft_id=sid,action="move")["error"]
        print("PASS injected live read, view commands, safe action list, strict parameters, CLI parity")
        # Four processes create sibling revisions concurrently, including the
        # first publication of the inbox's private receipt key.
        with ThreadPoolExecutor(max_workers=4) as pool:
            siblings=list(pool.map(lambda i:cli("compose",draft_id=sid,title="平行草稿"+str(i)),range(4)))
        assert len({item["draft_id"] for item in siblings})==4
        assert not any(p.name.endswith(".pending") for p in folder.iterdir())
        for sibling in siblings:
            private(sibling)
            assert call("focus",draft_id=sid,action="apply",target_id=sibling["draft_id"])["action"]=="apply"
        print("PASS concurrent first key and independent, complete revision publication")
        edits=[{"page":1,"format":{"size":5.5,"gap":0.25,"nib":0.4,"pitch":8,"variation":0.24,"style":"natural",
                "use_personal":True,"use_traits":True,"pen_rhythm":True,
                "ai_picks":[{"char":"丁","choice":"clear"},{"char":"十","choice":"reset"}]}}]
        result=call("compose",draft_id=sid,page_edits=edits)
        private(result)
        tid=result["draft_id"]
        assert result["source_id"]==sid and result["layout_ok"] and result["preferred_page"]==1
        changed=json.loads(draft(tid).read_bytes())
        assert changed["pages"][1]==src["pages"][1] and changed["custom"]==src["custom"]
        q=changed["pages"][0]
        assert q["personal"]==src["pages"][0]["personal"] and q["style"]["penRhythm"]
        assert (q["style"]["size"],q["style"]["gap"],q["style"]["nib"],q["style"]["pitch"])==(5.5,0.25,0.4,8)
        assert q["style"]["hand"]["alternatives"]["picks"]=={"丁":0}
        original_hand=src["pages"][0]["style"]["hand"]
        assert q["style"]["hand"]["alternatives"]["forms"]==original_hand["alternatives"]["forms"]
        assert q["style"]["hand"]["adjustment"]==original_hand["adjustment"]
        assert draft(sid).read_bytes()==original_bytes
        assert call("preview",draft_id=tid,img=True,max_edge=500)[1]!=call("preview",draft_id=sid,img=True,max_edge=500)[1]
        more=cli("compose",draft_id=sid,page_edits=[{"page":2,"format":{"size":4.7,"pitch":7,"face":"pen","use_traits":False}}],
                 fields=[{"field":"p2.1","signature":sig,"text":"记录实验结果。"}])
        private(more)
        newID=more["draft_id"]
        b=json.loads(draft(newID).read_bytes())
        assert b["pages"][0]==src["pages"][0] and b["pages"][1]["style"]["face"]=="pen"
        assert b["pages"][1]["style"]["useTraits"] is False and b["pages"][1]["style"]["hand"]==src["pages"][1]["style"]["hand"]
        assert b["pages"][1]["zones"][0]["size"]==4.7 and b["pages"][1]["zones"][0]["pitch"]==7
        assert b["pages"][1]["zones"][1:]==src["pages"][1]["zones"][1:]
        assert b["pages"][1]["background"]==src["pages"][1]["background"]
        assert call("templates",draft_id=newID)["pages"][1]["fields"][0]["signature"]!=sig
        assert call("compose",draft_id=newID,fields=[{"field":"p2.1","signature":sig,"text":"覆盖"}],fail=True)
        child=call("compose",draft_id=tid,page_edits=[{"page":1,"text":"丁十","format":{"ai_picks":[{"char":"丁","choice":"joined"}]}}])
        private(child)
        assert call("templates",draft_id=child["draft_id"])["pages"][0]["format"]["ai_picks"]==[{"char":"丁","choice":"joined"}]
        print("PASS per-page pen styles, precomputed picks/reset, original and background inheritance, field signature")
        def apply(target,fail=False):
            return call("focus",draft_id=sid,action="apply",target_id=target,fail=fail)
        assert apply(tid)["target_id"]==tid and apply(newID)["target_id"]==newID
        assert cli("focus",draft_id=sid,action="apply",target_id=tid)["target_id"]==tid
        assert apply(child["draft_id"],fail=True)  # grandchild, not direct revision
        assert cli("focus",draft_id=newID,action="apply",target_id=tid,fail=True)["error"]
        random_copy=str(uuid.uuid4()).upper()
        draft(random_copy).write_bytes(draft(tid).read_bytes())
        receipt=folder/("."+tid+".revision")
        duplicate=folder/("."+random_copy+".revision")
        duplicate.write_bytes(receipt.read_bytes());duplicate.chmod(0o600)
        assert apply(random_copy,fail=True)
        assert receipt.stat().st_mode & 0o777==0o600 and (folder/".revision-key").stat().st_mode & 0o777==0o600
        for file in [draft(sid),draft(tid),receipt]:
            was=file.read_bytes()
            file.write_bytes(was+b" " if file.suffix==".luobi" else bytes([was[0]^1])+was[1:])
            assert apply(tid,fail=True)
            file.write_bytes(was)
        assert apply(tid)["target_id"]==tid and draft(sid).read_bytes()==original_bytes
        assert cli("focus",draft_id=tid,action="apply",target_id=child["draft_id"])["action"]=="apply"
        print("PASS cross-process source binding, stale source, tampered target, copied/sibling/grandchild receipts")
        invalid_edits=[
            {"page_edits":[{"page":3,"text":"无"}]},
            {"page_edits":[{"page":2,"text":"无"}]},
            {"page_edits":[{"page":1,"text":"甲"},{"page":1,"text":"乙"}]},
            {"page_edits":[{"page":1,"format":{}}]},
            {"page_edits":[{"page":1,"text":"甲"}],"text":"乙"},
            {"fields":[{"field":"p2.1","signature":"0"*64,"text":"无"}]},
            {"fields":[{"field":"p2.1","page":1,"text":"无"}]},
            {"fields":[{"field":"p2.2","signature":sig,"rows":[]}]},
            {"fields":[{"field":"p2.3","text":"错误"}]},
            {"fields":[{"field":"p2.1","text":"一"},{"field":second["fields"][0]["id"],"text":"二"}]},
            {"pages":[{"text":"错误"}]},{"template":"plain"},{"custom":{}},{"hand":{}}
        ]
        one={"char":"丁","choice":"clear"}
        bad_formats=[{"use_personal":1},{"use_traits":"yes"},{"pen_rhythm":0},
                     {"face":"notAFont"},{"size":4.8,"pitch":3},{"nib":1.51},{"gap":9},
                     {"ai_picks":[one,one]},{"ai_picks":[dict(one,choice="invent")]},
                     {"ai_picks":[dict(one,raw=[])]},{"ai_picks":[]},{"ai_picks":[one],"face":"line"},
                     {"ai_picks":[one],"use_personal":False},{"ai_picks":[one],"use_traits":False},
                     {"hand":{}},{"glyphs":{}},{"alternatives":{}},{"picks":{"甲":1}},{"background":"file:///tmp"}]
        bad_formats.extend({"ai_picks":[dict(one,char=c)]} for c in ["","丁丁","丁\ufe00","1","测","甲","云","A"])
        invalid_edits.extend({"page_edits":[{"page":1,"format":fmt}]} for fmt in bad_formats)
        before=set(folder.iterdir())
        for args in invalid_edits:
            assert call("compose",draft_id=sid,fail=True,**args)
        assert call("compose",template="plain",format={"ai_picks":[one]},fail=True)
        assert call("compose",template="plain",page_edits=edits,fail=True)
        assert set(folder.iterdir())==before and draft(sid).read_bytes()==original_bytes
        # Invalid stored profiles and backgrounds must fail before returning
        # even a template summary or creating a derived file.
        for field in ["profile","image"]:
            damaged=json.loads(original_bytes)
            if field=="profile":damaged["pages"][0]["style"]["hand"]["alternatives"]["picks"]["丁"]=999
            else:damaged["pages"][1]["background"]=base64.b64encode(b"not an image").decode()
            draft(random_copy).write_text(json.dumps(damaged))
            for tool in ["templates","compose","preview","preflight"]:
                assert call(tool,draft_id=random_copy,fail=True)
        print("PASS invalid edits, switches, wrong fields, corrupted profiles and invalid custom backgrounds")
        pages=call("templates",template="engine")["pages"]
        assert len(pages)==7 and pages[2]["fields"][0]["field"]=="p3.1"
        assert pages[5]["fields"][0]["table"]["columns"]==7 and pages[6]["fields"][0]["graph"]["source"]=="p6.1"
        assert pages[4]["reference"]=="纸张左上角" and pages[1]["reference"]=="页眉线左端"
        for k in ["plain","lab","engine","custom","calibration","engine_demo","lab_demo"]:
            assert call("templates",template=k)["pages"]
        print("PASS seven-page report, references and cross-page links")
        demo=call("compose",template="engine_demo")
        assert demo["layout_ok"] and demo["sample"] and demo["has_ink"] and demo["sheets"]==7
        did=demo["draft_id"];fp=Path(demo["path"])
        assert fp.parent==folder and fp.stat().st_mode & 0o777==0o600
        assert call("preflight",draft_id=did)["strokes"]==demo["strokes"]
        assert call("preflight",draft_id=did,page=3)["sheets"]==1
        meta,image=call("preview",img=True,draft_id=did,page=3,max_edge=950,backdrop=True)
        assert not meta["missing"] and meta["page"]==3 and meta["sample"] and int.from_bytes(image[20:24],"big")==950
        _,ink=call("preview",img=True,draft_id=did,page=3,max_edge=950,backdrop=False)
        inkmeta,auto=call("preview",img=True,draft_id=did,page=3,max_edge=950)
        assert image!=ink and auto==ink and not inkmeta["backdrop"] and inkmeta["output_layer"]=="ink_only"
        root=ET.parse(call("export",draft_id=did,page=3,format="svg")["path"]).getroot()
        assert root.attrib["width"]=="210mm" and root.attrib["height"]=="297mm"
        assert len(root.findall(".//{*}path"))==meta["strokes"] and not root.findall(".//{*}image") and not root.findall(".//{*}text")
        exported=call("export",draft_id=did,format="pdf",backdrop=True)
        assert not exported["backdrop"] and exported["output_layer"]=="ink_only"
        pdf=Path(exported["path"])
        assert pdf.read_bytes().startswith(b"%PDF") and pdf.stat().st_size>10000
        print("PASS real sample, preflight, preview ink-only/overprint, mm SVG and PDF",demo["strokes"],"strokes")
        source=call("compose",template="engine",fields=[{"field":"实验一目的","text":"测试仪器对输入的响应。"}])
        oldid=source["draft_id"];original=Path(source["path"]).read_bytes()
        assert not source["sample"] and source["layout_ok"]
        assert call("templates",draft_id=oldid)["pages"][1]["fields"][4]["text"].startswith("测试")
        matrix=[[800,"0.48","13.4",135,24,"1.18",85],[1400,"0.24","14.1",84,48,"0.72",86],[2400,"0.15","14.5",58,69,"0.47",89]]
        child=call("compose",draft_id=oldid,fields=[{"field":"p6.1","rows":matrix}],data_kind="example")
        assert child["sample"] and child["layout_ok"] and child["draft_id"]!=oldid and child["preferred_page"]==6
        assert child["pages"][5]["sheets"][0]["strokes"]>0 and child["pages"][6]["sheets"][0]["strokes"]>0
        assert Path(source["path"]).read_bytes()==original
        newbook=json.loads(Path(child["path"]).read_text())
        for i in [5,6]:
            assert any(z["isLegend"] and "非实测" in z["text"] for z in newbook["pages"][i]["zones"])
        assert call("templates",draft_id=child["draft_id"])["pages"][5]["fields"][0]["text"].startswith("800\t0.48")
        print("PASS field edits, copy-on-write, numeric precision and page 6 -> 7 curve update")
        custom={"template":"custom","data_kind":"example","title":"转速模拟","preferred_page":2,
              "format":{"style":"natural","variation":0.45,"nib":0.38},
              "pages":[{"title":"内容","paper":"A4","reference_mm":[[22,19],[181,19]],
                 "elements":[
                    {"type":"text","name":"正文","rect_mm":[20,30,170,25],"text":"记录观测值。"},
                    {"type":"formula","name":"公式","rect_mm":[20,62,160,16],"text":"P=\\frac{Tn}{9550}"},
                    {"type":"table","name":"记录","rect_mm":[20,87,160,60],"table":{"labels":["转速","转矩"]},"rows":[[800,"2.50"],[900,"3.10"],[1100,"3.60"]]},
                    {"type":"drawing","name":"三角形","rect_mm":[22,160,60,30],"paths":[[[0,1],[0.5,0],[1,1],[0,1]]]}]},
                 {"title":"曲线","size_mm":[176,250],"elements":[
                    {"type":"plot","name":"转矩曲线","rect_mm":[20,50,130,100],"graph":{"source":"记录","x_column":1,"y_column":2,"caption":"转矩","x_label":"n","y_label":"T","style":"smooth"}}]}]}
        product=call("compose",**custom)
        assert product["layout_ok"] and product["preferred_page"]==2
        proj=json.loads(Path(product["path"]).read_text())
        assert proj["pages"][0]["reference"]["a"]["x"]==22
        assert proj["pages"][0]["zones"][2]["id"]==proj["pages"][1]["zones"][0]["graph"]["source"]
        assert proj["pages"][0]["zones"][2]["text"].startswith("800\t2.50")
        assert proj["pages"][1]["style"]["variation"]==.45
        assert all(any(z["isLegend"] and "非实测" in z["text"] for z in p["zones"]) for p in proj["pages"])
        assert call("preview",draft_id=product["draft_id"],img=True)[0]["page"]==2
        print("PASS custom paper, reference points, formulas, paths, tables, charts and field linkage")
        # S06. The preprinted rectangle is the physical data viewport, not
        # the old chart box with label margins. Keep the example mark outside
        # the plot. A linked table on page 1 must not reappear on page 2.
        rect=[45,150,120,72]
        values=[[1,1],[2,3],[3,4],[4,3],[5,1]]
        fixed={"x_range":[0,6],"y_range":[0,6]}
        graph={"source":"p1.1","x_column":1,"y_column":2,"style":"smooth","axes":True,"points":True,
               "caption":"原图标题","x_label":"时间","y_label":"量值","x_ticks":7,"y_ticks":7,**fixed}
        chart={"type":"plot","name":"坐标图","rect_mm":rect,"graph":graph}
        regular=call("compose",template="custom",data_kind="example",pages=[
            {"elements":[{"type":"table","name":"数据","rect_mm":[20,20,100,45],"rows":values}]},
            {"elements":[chart]}])
        def graph_field(report):
            return call("templates",draft_id=report["draft_id"])["pages"][1]["fields"][0]
        old=graph_field(regular)
        assert old["rect_role"]=="chart_box" and old["draws_axes"] and old["graph"]==dict(graph,printed_axes=False)
        printed=call("compose",draft_id=regular["draft_id"],fields=[
            {"field":"p2.1","signature":old["signature"],"graph":{"printed_axes":True}}])
        assert printed["layout_ok"] and printed["sample"]
        field=graph_field(printed)
        assert field["graph"]==dict(graph,printed_axes=True) and field["rect_mm"]==rect
        assert field["rect_role"]=="plot_area" and not field["draws_axes"] and field["signature"]!=old["signature"]
        stored=json.loads(draft(printed["draft_id"]).read_bytes())
        assert stored["version"]==2 and [p["version"] for p in stored["pages"]]==[1,2]
        def plot_paths(report,page=2):
            out=call("export",draft_id=report["draft_id"],format="svg",page=page)
            root=ET.parse(out["path"]).getroot()
            assert not root.findall(".//{*}image") and not root.findall(".//{*}text")
            paths=[]
            for path in root.findall(".//{*}path"):
                points=[tuple(map(float,s.split())) for s in path.attrib["d"][1:].split(" L")]
                if max(y for x,y in points)<12:continue  # separate mandatory example provenance
                assert all(45<=x<=165 and 150<=y<=222 for x,y in points),points[:3]
                paths.append(points)
            return paths
        def verify_plot(report,peak):
            paths=plot_paths(report)
            rings=[p for p in paths if p[0]==p[-1]]
            assert len(paths)==9 and len(rings)==5
            centers=[]
            for ring in rings:
                assert len(ring)==25
                xs,ys=zip(*ring)
                assert max(xs)-min(xs)==2 and max(ys)-min(ys)==2
                centers.append(((max(xs)+min(xs))/2,(max(ys)+min(ys))/2))
            assert sorted(centers)==[(65,210),(85,186),(105,peak),(125,186),(145,210)]
            return paths
        original_plot=verify_plot(printed,174)
        edited=call("compose",draft_id=printed["draft_id"],fields=[
            {"field":"p1.1","rows":values[:2]+[[3,5]]+values[3:]}])
        assert edited["layout_ok"] and graph_field(edited)==field
        assert verify_plot(edited,162)!=original_plot and verify_plot(printed,174)==original_plot
        line_only=call("compose",draft_id=edited["draft_id"],fields=[
            {"field":"p2.1","graph":dict(field["graph"],points=False,style="line")}])
        assert plot_paths(line_only)==[[(65,210),(85,186),(105,162),(125,186),(145,210)]]
        restored=call("compose",draft_id=printed["draft_id"],fields=[
            {"field":"p2.1","graph":{"printed_axes":False}}])
        assert graph_field(restored)["graph"]==old["graph"] and graph_field(restored)["draws_axes"]
        assert json.loads(draft(restored["draft_id"]).read_bytes())["pages"][1]["version"]==1
        # Direct, independent graph with explicit ranges; disabling ordinary
        # axes alone must not implicitly opt legacy documents into this mode.
        inline={"type":"plot","name":"散点","rect_mm":rect,"rows":values}
        exact={"printed_axes":True,"axes":False,"style":"line","points":False,**fixed}
        direct=call("compose",template="custom",data_kind="example",pages=[{"elements":[dict(inline,graph=exact)]}])
        assert plot_paths(direct,1)==[[(65,210),(85,186),(105,174),(125,186),(145,210)]]
        hidden=call("compose",draft_id=direct["draft_id"],fields=[{"field":"p1.1","graph":{"printed_axes":False}}])
        simple=call("templates",draft_id=hidden["draft_id"])["pages"][0]["fields"][0]
        assert simple["rect_role"]=="chart_box" and not simple["draws_axes"] and not simple["graph"]["printed_axes"]
        before=set(folder.iterdir())
        for invalid in [{},{"x_range":[0,6]},{"y_range":[0,6]},dict(fixed,x_range=[6,0]),dict(fixed,y_range=[3,3]),
                        dict(fixed,x_range=[0,1e-12]),dict(fixed,y_range=[False,6]),dict(fixed,x_range=[6]),
                        dict(fixed,y_range=[0,2,6]),dict(fixed,printed_axes=1),dict(fixed,printed_axes="true")]:
            empty={"type":"plot","name":"图","rect_mm":rect,"graph":{"printed_axes":True,**invalid}}
            assert call("compose",template="custom",pages=[{"elements":[empty]}],fail=True)
        assert call("compose",draft_id=printed["draft_id"],fields=[
            {"field":"p2.1","graph":{"x_range":[3,3]}}],fail=True)
        assert call("compose",draft_id=product["draft_id"],fields=[
            {"field":"p2.1","graph":{"printed_axes":True}}],fail=True)
        assert set(folder.iterdir())==before
        print("PASS preprinted axes, S06 physical coordinates, linked edits, no chart labels, range validation and legacy modes")
        overflow=call("compose",template="custom",pages=[{"elements":[{"type":"text","name":"框","rect_mm":[10,10,5,5],"text":"文字太多无法放进小框"}]}])
        assert not overflow["layout_ok"]
        assert call("export",draft_id=overflow["draft_id"],format="pdf",fail=True)
        missing=call("compose",template="plain",text="🐚")
        assert not missing["layout_ok"]
        assert call("export",draft_id=missing["draft_id"],format="svg",fail=True)
        many=call("compose",template="plain",text="一二三四五六七八九十。\n"*60)
        assert many["sheets"]>=2 and call("preview",draft_id=many["draft_id"],sheet=2,img=True)[0]["sheet"]==2
        print("PASS overflow, missing glyphs and multi-sheet preview")
        bad=[
            {"draft_id":"../../secret"},
            {"template":"engine_demo","data_kind":"measured"},
            {"template":"engine","fields":[{"field":"p3.1","rows":[[1,2,3]]}],"data_kind":"measured"},
            {"template":"engine","fields":[{"field":"p6.1","rows":matrix}]},
            {"template":"engine","fields":[{"field":"p3.1","text":"a\nb"}],"data_kind":"no_data"},
            {"template":"engine","fields":[{"field":"p3.3","rows":[[1,2],[3,4]]}],"data_kind":"measured"},
            {"template":"engine","fields":[{"field":"不存在","text":"xx"}]},
            {"template":"engine","preferred_page":True},
            {"template":"engine","preferred_page":0},
            {"template":"engine","fields":[{"field":"p1.1","size":120}]},
            {"template":"custom","pages":[{"size_mm":[200]}]},
            {"template":"custom","pages":[{"elements":[{"name":"x","type":"drawing","rect_mm":[0,0,10,10],"paths":[[[0,0],[1,2]]]}]}]},
            {"template":"plain","path":"/tmp/inject"},
            {"text":"test","format":{"size":"x"}},
            {"template":"custom","pages":[{"elements":[{"type":"text","name":"x","rect_mm":[0,0,1000,15]}]}]},
            {"template":"custom","pages":[{"elements":[{"type":"text","name":"x","rect_mm":[0,0,10,10],"raw":"M3"}]}]},
        ]
        before=set(folder.iterdir())
        for args in bad:assert call("compose",fail=True,**args)
        assert set(folder.iterdir())==before
        for method in ["preflight","preview","open","export","templates"]:
            assert call(method,draft_id="../../unrelated",fail=True,**({"format":"pdf"} if method=="export" else {}))
        other=str(uuid.uuid4()).upper()
        link=folder/(other+".luobi");link.symlink_to(fp)
        assert call("templates",draft_id=other,fail=True)
        link.unlink()
        print("PASS invalid provenance, shape, dimensions, path, symlink and unsupported input")
        assert cli("templates",template="engine")["pages"][0]["title"]=="封面"
        assert cli("compose",template="plain",text="短句")["layout_ok"]
        assert Path(cli("preview",draft_id=did,page=3)["path"]).read_bytes()[:4]==b"\x89PNG"
        assert cli("export",draft_id=did,format="pdf",backdrop=False)["path"].endswith(".pdf")
        assert cli("bogus",fail=True)["error"]
        print("PASS CLI parity and error codes")
        print("PASS",count,"RPC requests")
    finally:
        proc.stdin.close()
        assert proc.wait(timeout=10)==0
if __name__=="__main__":
    with tempfile.TemporaryDirectory(prefix="checks-",dir=Path(sys.argv[1]).resolve().parent) as d:
        exercise(sys.argv[1],Path(d)/"Inbox")
