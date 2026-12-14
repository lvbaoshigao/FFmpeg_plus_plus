#include "plugin_analysis.h"
#include "plugin_ffmpeg.h"
#include "subprocess.h"
#include "probe.h"
#include "json_io.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <limits>
#include <set>
#include <stdexcept>
#include <thread>

namespace fs = std::filesystem;
using namespace ffmpegpp;
namespace {
std::string ffmpegTool = FFMPEGPP_TEST_FFMPEG, ffprobeTool = FFMPEGPP_TEST_FFPROBE;
void require(bool value, const std::string& message) { if (!value) throw std::runtime_error(message); }
void near(double value, double expected, double tolerance, const char* message) {
    require(std::abs(value-expected) <= tolerance,message);
}
void expect(const char* code, const std::function<void()>& run) {
    try { run(); } catch (const PluginAnalysisError& e) { require(e.what()==std::string(code),std::string("expected ")+code+", got "+e.what()); return; }
    throw std::runtime_error(std::string("expected ")+code);
}
json analysis(const std::string& name) {
    json options;
    if (name == "loudness") options = {{"target_i",-16},{"target_tp",-1.5},{"target_lra",7},{"dual_mono",false}};
    else if (name == "silence") options = {{"threshold_db",-45},{"min_silence_seconds",0.25}};
    else options = {{"black_threshold",24.0/255},{"sample_count",6}};
    return {{"id","analysis-1"},{"method","media.analyze"},{"analyzer",name},
        {"stream",{{"type",name=="crop"?"video":"audio"},{"index",0}}},{"options",options}};
}
json params(const std::string& path, const std::string& name) {
    return {{"input",path},{"input_type",name=="crop"?"video":"audio"},{"analysis",analysis(name)},{"timeout_ms",120000}};
}
const std::string testSource = "ffmpegpp_0123456789abcdef0123456789abcdef";
std::string logLine(const char* filter, const std::string& body) {
    return "["+std::string(filter)+"@"+testSource+" @ 0x1] [info] "+body;
}
std::string sampleLine(int n, int rate = 48000, int frame = 0, std::int64_t pts = 0) {
    return logLine("ashowinfo","n:"+std::to_string(frame)+" pts:"+std::to_string(pts)+
        " pts_time:"+std::to_string(static_cast<double>(pts)/rate)+" fmt:s16 channels:1 chlayout:mono rate:"+
        std::to_string(rate)+" nb_samples:"+std::to_string(n)+" checksum:00000000 plane_checksums: [ 00000000 ]");
}
void feedSamples(PluginAudioAnalysisParser& parser, std::int64_t total) {
    for (std::int64_t pts=0, frame=0;pts<total;pts+=65536,++frame)
        parser.feed(sampleLine(static_cast<int>(std::min<std::int64_t>(65536,total-pts)),48000,static_cast<int>(frame),pts));
}
void loudnorm(PluginAudioAnalysisParser& parser, const std::string& value = "-23", bool missing = false) {
    parser.feed(logLine("loudnorm",""));
    parser.feed("{");
    parser.feed("\"input_i\":\""+value+"\",");
    parser.feed("\"output_i\":\"-16\",\"output_tp\":\"-1.5\",\"output_lra\":\"4\",\"output_thresh\":\"-26\",\"normalization_type\":\"linear\",");
    parser.feed("\"input_tp\":\"-6\",\"input_lra\":\"4\",\"input_thresh\":\"-33\""+(missing?std::string():",\"target_offset\":\"0.13\""));
    parser.feed("}");
}
void silenceEvent(PluginAudioAnalysisParser& parser, const std::string& event) {
    const bool start=event.rfind("silence_start: ",0)==0;
    const auto separator=event.find(" | silence_duration: ");
    const auto value=event.substr(start?15:13,separator==std::string::npos?std::string::npos:separator-13);
    double seconds=0;
    try {seconds=std::stod(value)+(start?0.25:0);} catch (...) {}
    if (!std::isfinite(seconds)) seconds=0;
    const auto frame=static_cast<std::int64_t>(seconds*48000)/256;
    parser.feed(logLine("ametadata","frame:"+std::to_string(frame)+" pts:"+std::to_string(frame*256)+
        " pts_time:"+std::to_string(static_cast<double>(frame*256)/48000)));
    parser.feed(logLine("ametadata",std::string(start?"lavfi.silence_start=":"lavfi.silence_end=")+value));
    if (!start && separator!=std::string::npos)
        parser.feed(logLine("ametadata","lavfi.silence_duration="+event.substr(separator+21)));
}
void requestAndParsers() {
    const auto valid = params("/host/audio.wav","loudness");
    validatePluginAnalysisParams(valid);
    for (auto mutate : std::vector<std::function<void(json&)>>{
        [](json& p){p["arguments"]=json::array({"-i","secret"});},
        [](json& p){p["analysis"]["options"]["path"]="secret";},
        [](json& p){p["analysis"]["analyzer"]="unknown";},
        [](json& p){p["analysis"]["id"]="bad\n";},
        [](json& p){p["analysis"]["id"]=std::string(129,'a');},
        [](json& p){p["analysis"]["stream"]["index"]=true;},
        [](json& p){p["analysis"]["stream"]["index"]=16;},
        [](json& p){p["analysis"]["stream"]["type"]="video";},
        [](json& p){p["analysis"]["options"]["target_i"]="-16";},
        [](json& p){p["analysis"]["options"]["target_i"]=std::numeric_limits<double>::infinity();},
        [](json& p){p["analysis"]["options"]["target_i"]=std::numeric_limits<double>::quiet_NaN();},
        [](json& p){p["analysis"]["options"]["target_lra"]=51;},
        [](json& p){p["analysis"]["options"]["dual_mono"]=1;},
        [](json& p){p["timeout_ms"]=120001;},
        [](json& p){p["timeout_ms"]=1.0;}
    }) { auto p=valid; mutate(p); expect("invalid_host_request",[&]{validatePluginAnalysisParams(p);}); }
    auto oversized=valid;oversized["analysis"]["options"]["extra"]=std::string(5000,'x');
    expect("host_budget",[&]{validatePluginAnalysisParams(oversized);});
    auto overSamples=params("/host/video.mkv","crop");overSamples["analysis"]["options"]["sample_count"]=13;
    expect("invalid_host_request",[&]{validatePluginAnalysisParams(overSamples);});
    for (const auto* value : {"-inf","Inf","NaN"}) {
        PluginAudioAnalysisParser p(analysis("loudness"),48000,testSource); p.feed(sampleLine(48000)); loudnorm(p,value);
        require(p.finish().at("reason")=="non_finite_measurement","non-finite no_result");
    }
    PluginAudioAnalysisParser out(analysis("loudness"),48000,testSource); out.feed(sampleLine(48000)); loudnorm(out,"-100");
    require(out.finish().at("reason")=="measurement_out_of_range","out-of-range no_result");
    PluginAudioAnalysisParser good(analysis("loudness"),48000,testSource); good.feed(sampleLine(48000)); loudnorm(good);
    near(good.finish().at("data").at("target_offset"),0.13,0.00001,"target offset preserved");
    for (const auto* value : {"bad","-16 dB"}) {
        PluginAudioAnalysisParser p(analysis("loudness"),48000,testSource); p.feed(sampleLine(48000)); loudnorm(p,value);
        expect("analysis_invalid_measurement",[&]{p.finish();});
    }
    PluginAudioAnalysisParser missing(analysis("loudness"),48000,testSource); missing.feed(sampleLine(48000)); loudnorm(missing,"-23",true);
    expect("analysis_invalid_measurement",[&]{missing.finish();});
    PluginAudioAnalysisParser multiple(analysis("loudness"),48000,testSource); multiple.feed(sampleLine(48000)); loudnorm(multiple); loudnorm(multiple);
    expect("analysis_invalid_measurement",[&]{multiple.finish();});
    PluginAudioAnalysisParser huge(analysis("loudness"),48000,testSource); huge.feed(std::string(8193,'x'));
    expect("host_budget",[&]{huge.finish();});
    PluginAudioAnalysisParser longAudio(analysis("silence"),8000,testSource);
    for (int i=0;i<1758;++i) longAudio.feed(sampleLine(65536,8000,i,static_cast<std::int64_t>(i)*65536));
    expect("analysis_unsupported_input",[&]{longAudio.finish();});
    PluginAudioAnalysisParser badRate(analysis("silence"),48000,testSource); badRate.feed(sampleLine(1000,44100));
    expect("analysis_unsupported_input",[&]{badRate.finish();});
    PluginAudioAnalysisParser silence(analysis("silence"),48000,testSource);
    feedSamples(silence,7*48000);
    for (const auto* event : {"silence_start: 0","silence_end: 1 | silence_duration: 1","silence_start: 3","silence_end: 4 | silence_duration: 1","silence_start: 6"})
        silenceEvent(silence,event);
    const auto trim=silence.finish().at("data");
    require(trim.at("trim_start_seconds")==1 && trim.at("trim_end_seconds")==6,"trim preserves interior pause and closes EOF");
    PluginAudioAnalysisParser badEvent(analysis("silence"),48000,testSource); badEvent.feed(sampleLine(48000));
    silenceEvent(badEvent,"silence_end: 1 | silence_duration: 1");
    expect("analysis_invalid_measurement",[&]{badEvent.finish();});
    PluginAudioAnalysisParser full(analysis("silence"),48000,testSource); full.feed(sampleLine(48000));
    silenceEvent(full,"silence_start: 0");
    require(full.finish().at("status")=="all_silent","full silence explicit");
    PluginAudioAnalysisParser micro(analysis("silence"),48000,testSource); micro.feed(sampleLine(48000));
    silenceEvent(micro,"silence_start: 0.0005");
    require(micro.finish().at("status")=="ok","half millisecond content is not all_silent");
    std::vector<PluginCropSample> samples;
    for (int i=0;i<6;++i) samples.push_back({true,true,i,320,240,33,286,41,198});
    auto crop=pluginCropResult(analysis("crop"),4,320,240,samples).at("data");
    require(crop.at("x")==32 && crop.at("y")==40 && crop.at("w")==256 && crop.at("h")==160,"outward even alignment");
    samples[5].x1=0; samples[5].x2=319; samples[5].y1=0; samples[5].y2=239;
    require(pluginCropResult(analysis("crop"),4,320,240,samples).at("reason")=="no_black_borders","union includes full-frame sample");
    for (auto& s:samples) s.pts=0;
    require(pluginCropResult(analysis("crop"),4,320,240,samples).at("reason")=="insufficient_samples","deduplicate actual PTS");
    for (size_t i=0;i<samples.size();++i) {samples[i].pts=i;samples[i].x1=10;samples[i].x2=19;samples[i].y1=10;samples[i].y2=19;}
    require(pluginCropResult(analysis("crop"),4,320,240,samples).at("reason")=="unsafe_crop","small content rejected");
    samples[0].x2=400;
    expect("analysis_invalid_measurement",[&]{pluginCropResult(analysis("crop"),4,320,240,samples);});
    PluginCropSampleParser black(320,240,0,testSource);
    black.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] config in time_base: 1/1000, frame_rate: 25/1");
    black.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] n:0 pts:0 pts_time:0 fmt:yuv420p sar:1/1 s:320x240 i:P iskey:1 type:I checksum:00000000 plane_checksum:[00000000] mean:[0] stdev:[0.0]");
    black.feed("[cropdetect@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] x1:319 x2:0 y1:239 y2:0 w:-318 h:-238 x:318 y:238 pts:0 t:0 limit:0.09 crop=-318:-238:318:238");
    require(!black.finish().content,"valid all-black sentinel is no-content sample");
    PluginCropSampleParser badBlack(320,240,0,testSource);
    badBlack.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] config in time_base: 1/1000, frame_rate: 25/1");
    badBlack.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] n:0 pts:0 pts_time:0 fmt:yuv420p sar:1/1 s:320x240 i:P iskey:1 type:I checksum:00000000 plane_checksum:[00000000] mean:[0] stdev:[0.0]");
    badBlack.feed("[cropdetect@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] x1:-1 x2:0 y1:0 y2:0 w:2 h:2 x:0 y:0 pts:0 t:0 limit:0.09 crop=2:2:0:0");
    expect("analysis_invalid_measurement",[&]{badBlack.finish();});
    PluginCropSampleParser badSize(320,240,0,testSource);
    badSize.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] config in time_base: 1/1000, frame_rate: 25/1");
    badSize.feed("[showinfo@ffmpegpp_0123456789abcdef0123456789abcdef @ 0x1] [info] n:0 pts:0 pts_time:0 fmt:yuv420p sar:1/1 s:640x480 i:P iskey:1 type:I checksum:00000000 plane_checksum:[00000000] mean:[0] stdev:[0.0]");
    expect("analysis_unsupported_input",[&]{badSize.finish();});
    PluginAudioAnalysisParser reversed(analysis("silence"),48000,testSource);reversed.feed(sampleLine(48000));
    silenceEvent(reversed,"silence_start: 0.5");
    silenceEvent(reversed,"silence_end: 0.3 | silence_duration: 0.2");
    expect("analysis_invalid_measurement",[&]{reversed.finish();});
    PluginAudioAnalysisParser nonfinite(analysis("silence"),48000,testSource);nonfinite.feed(sampleLine(48000));
    silenceEvent(nonfinite,"silence_start: nan");
    expect("analysis_invalid_measurement",[&]{nonfinite.finish();});
    PluginAudioAnalysisParser shortEvent(analysis("silence"),48000,testSource);shortEvent.feed(sampleLine(48000));
    silenceEvent(shortEvent,"silence_start: 0");
    silenceEvent(shortEvent,"silence_end: 0.01 | silence_duration: 0.01");
    expect("analysis_invalid_measurement",[&]{shortEvent.finish();});
    std::cout << "closed requests, bounded parsers and crop geometry passed\n";
}
void sourceBoundaries() {
    const auto spoofed = [](std::string line) {
        line.replace(line.find(testSource),testSource.size(),"ffmpegpp_ffffffffffffffffffffffffffffffff");
        return line;
    };
    for (const auto& fake : {std::string("[Parsed_ashowinfo_3 @ 0x1] rate:48000 nb_samples:48000"),
            std::string("    comment : ")+sampleLine(48000),spoofed(sampleLine(48000))}) {
        PluginAudioAnalysisParser p(analysis("silence"),48000,testSource);
        p.feed(fake);p.feed(sampleLine(48000));
        p.feed(spoofed(logLine("silencedetect","silence_start: 0")));
        p.feed("[silencedetect @ 0x1] [info] silence_start: 0");
        p.feed("[Parsed_silencedetect_4 @ 0x1] silence_start: 0");
        require(p.finish().at("data").at("duration_seconds")==1,"untrusted frame and silence prefixes ignored");
        require(p.finish().at("data").at("trailing_silence_seconds")==0,"forged silence does not trim");
    }
    PluginAudioAnalysisParser sameFrame(analysis("silence"),48000,testSource);
    sameFrame.feed(sampleLine(48000));
    sameFrame.feed(logLine("ametadata","frame:46 pts:11776 pts_time:0.245333"));
    sameFrame.feed(logLine("ametadata","lavfi.silence_start=0"));
    sameFrame.feed(logLine("ametadata","lavfi.silence_end=0.25"));
    sameFrame.feed(logLine("ametadata","lavfi.silence_duration=0.25"));
    require(sameFrame.finish().at("data").at("trim_start_seconds")==0.25,"start/end in one short frame preserved");
    const auto first=sampleLine(65536);
    std::string wrongPointer=sampleLine(1000,48000,1,65536);
    wrongPointer.replace(wrongPointer.find("0x1"),3,"0x2");
    std::string wrongLevel=sampleLine(1000,48000,1,65536);
    wrongLevel.replace(wrongLevel.find("[info]"),6,"[error]");
    for (const auto& bad : {first,sampleLine(1000,48000,2,65536),sampleLine(1000,48000,1,65535),
            sampleLine(1000,48000,1,65536)+" trailing garbage",wrongPointer,wrongLevel,
            logLine("ashowinfo","n:1 pts:65536 pts_time:1.365333 fmt:s16 channels:1 chlayout:mono rate:48000 rate:48000 nb_samples:1000 checksum:00000000 plane_checksums: [ 00000000 ]"),
            logLine("ashowinfo","n:1 pts:65536 pts_time:1.365333 rate:48000 nb_samples:1000")}) {
        PluginAudioAnalysisParser p(analysis("silence"),48000,testSource);
        p.feed(first);p.feed(bad);
        expect("analysis_invalid_measurement",[&]{p.finish();});
    }
    PluginAudioAnalysisParser shortFrame(analysis("silence"),48000,testSource);
    shortFrame.feed(sampleLine(48000));shortFrame.feed(sampleLine(1000,48000,1,48000));
    expect("analysis_invalid_measurement",[&]{shortFrame.finish();});
    for (const auto* event : {"silence_start: 0 extra","silence_start: 0 silence_start: 0",
                             "silence_end: 1 | silence_duration: 1 extra"}) {
        PluginAudioAnalysisParser p(analysis("silence"),48000,testSource);
        p.feed(sampleLine(48000));silenceEvent(p,event);
        expect("analysis_invalid_measurement",[&]{p.finish();});
    }
    PluginAudioAnalysisParser bare(analysis("loudness"),48000,testSource);
    bare.feed(sampleLine(48000));bare.feed("{");bare.feed("}");
    expect("analysis_invalid_measurement",[&]{bare.finish();});
    PluginAudioAnalysisParser isolated(analysis("loudness"),48000,testSource);
    isolated.feed(spoofed(logLine("loudnorm","")));isolated.feed("{");isolated.feed("}");
    isolated.feed(sampleLine(48000));loudnorm(isolated);
    require(isolated.finish().at("data").at("input_i")==-23,"unclaimed JSON cannot supply loudness");
    PluginAudioAnalysisParser duplicate(analysis("loudness"),48000,testSource);
    duplicate.feed(sampleLine(48000));loudnorm(duplicate,"-23\",\"input_i\":\"-24");
    expect("analysis_invalid_measurement",[&]{duplicate.finish();});
    const auto config=logLine("showinfo","config in time_base: 1/1000, frame_rate: 25/1");
    const auto frame=logLine("showinfo","n:0 pts:0 pts_time:0 fmt:yuv420p sar:1/1 s:320x240 i:P iskey:1 type:I checksum:00000000 plane_checksum:[00000000] mean:[0] stdev:[0.0]");
    const auto crop=logLine("cropdetect","x1:32 x2:287 y1:40 y2:199 w:256 h:160 x:32 y:40 pts:0 t:0 limit:0.09 crop=256:160:32:40");
    PluginCropSampleParser clean(320,240,0,testSource);
    clean.feed(spoofed(config));clean.feed("comment: "+frame);clean.feed(spoofed(crop));
    clean.feed(config);clean.feed(frame);
    clean.feed(logLine("showinfo","User Data= [Parsed_cropdetect_1 @ 0x1] x1:0 x2:319 y1:0 y2:239"));
    clean.feed(crop);
    require(clean.finish().x1==32 && clean.finish().y1==40,"metadata and side-data diagnostics cannot form crop rectangles");
    for (const auto& bad : {crop+" extra",logLine("cropdetect","x1:32 x2:287 y1:40 y2:199"),
            logLine("cropdetect","x1:32 x2:287 y1:40 y2:199 w:256 h:160 x:32 y:40 pts:1 t:0 limit:0.09 crop=256:160:32:40")}) {
        PluginCropSampleParser p(320,240,0,testSource);p.feed(config);p.feed(frame);p.feed(bad);
        expect("analysis_invalid_measurement",[&]{p.finish();});
    }
    std::cout << "host-only sources, complete records, frame/PTS integrity and adjacent parser rejection passed\n";
}
void legacyLogRecords() {
    for (const auto* position : {"78", "-1"}) {
        auto line = sampleLine(48000);
        line.insert(line.find(" fmt:"),std::string(" pos:")+position);
        PluginAudioAnalysisParser parser(analysis("silence"),48000,testSource);
        parser.feed(line);
        require(parser.finish().at("data").at("duration_seconds")==1,"FFmpeg 4.4 audio position preserves sample counting");
    }
    for (const auto* position : {"bad", "1 pos:2", "1 nb_samples:1", "12345678901234567890"}) {
        auto line = sampleLine(48000);
        line.insert(line.find(" fmt:"),std::string(" pos:")+position);
        PluginAudioAnalysisParser parser(analysis("silence"),48000,testSource);
        parser.feed(line);
        expect("analysis_invalid_measurement",[&]{parser.finish();});
    }
    const auto config = logLine("showinfo","config in time_base: 1/1000, frame_rate: 25/1");
    // Exact FFmpeg 4.4 syntax: padded position, trailing array backspace, no limit.
    const auto frame = logLine("showinfo","n:   0 pts:      0 pts_time:0       pos:       44 fmt:yuv420p sar:1/1 s:320x240"
        " i:P iskey:1 type:I checksum:39E3AD7A plane_checksum:[F0EBA915 2BAB822B 2BAB822B] mean:[133 128 128 \b] stdev:[109.3 0.0 0.0 \b]");
    const auto crop = logLine("cropdetect","x1:32 x2:287 y1:40 y2:199 w:256 h:160 x:32 y:40 pts:0 t:0.000000 crop=256:160:32:40");
    PluginCropSampleParser parser(320,240,0,testSource);
    parser.feed(config);parser.feed(frame);parser.feed(crop);
    require(parser.finish().content && parser.finish().x1==32 && parser.finish().y1==40,"FFmpeg 4.4 crop records preserve geometry");
    for (const auto* position : {"bad", "1 pos:2"}) {
        auto damaged = frame;
        damaged.replace(damaged.find("pos:       44"),13,std::string("pos:")+position);
        PluginCropSampleParser invalid(320,240,0,testSource);
        invalid.feed(config);invalid.feed(damaged);invalid.feed(crop);
        expect("analysis_invalid_measurement",[&]{invalid.finish();});
    }
    for (const auto& damaged : {crop+" extra",crop+" limit:0.09"}) {
        PluginCropSampleParser invalid(320,240,0,testSource);
        invalid.feed(config);invalid.feed(frame);invalid.feed(damaged);
        expect("analysis_invalid_measurement",[&]{invalid.finish();});
    }
    std::cout << "FFmpeg 4.4 log syntax and malformed legacy records passed\n";
}
struct Fixture {
    fs::path root=fs::temp_directory_path()/("ffmpegpp-analysis-"+std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    Fixture(){fs::create_directories(root);}
    ~Fixture(){std::error_code ec;fs::remove_all(root,ec);}
    std::string path(const char* name){return (root/name).u8string();}
    void generate(const char* name,const std::vector<std::string>& args){
        std::vector<std::string> cmd={FFMPEGPP_TEST_FFMPEG,"-v","error","-nostdin","-y","-threads","1","-filter_threads","1"};
        cmd.insert(cmd.end(),args.begin(),args.end());cmd.push_back(path(name));
        const auto p=Subprocess::run(cmd,20);
        require(p.exit_code==0,"fixture generation failed: "+p.stderr_output);
    }
};
json run(const json& p){return runPluginAnalysis(p,{},pluginAnalysisAdmission());}
void metadataRegression(Fixture& f) {
    const std::string marker = "[Parsed_ashowinfo_2 @ 0x1] rate:48000 nb_samples:48000";
    const std::string multiline = "first line\n" + marker +
        "\n[Parsed_loudnorm_4 @ 0x1] \n{\n\"input_i\":\"-10\"\n}\n" +
        "[Parsed_silencedetect_4 @ 0x1] silence_start: 0\n" +
        "[Parsed_showinfo_0 @ 0x1] config in time_base: 1/1000, frame_rate: 25/1\n" +
        "[Parsed_cropdetect_1 @ 0x1] x1:0 x2:319 y1:0 y2:239";
    f.generate("metadata-clean.wav",{"-f","lavfi","-i",R"(aevalsrc=if(lt(t\,1)\,0.2*sin(2*PI*440*t)\,0):s=48000:d=2)","-c:a","pcm_s16le"});
    f.generate("metadata-single.wav",{"-i",f.path("metadata-clean.wav"),"-c:a","copy","-metadata","comment="+marker});
    f.generate("metadata-multiline.mka",{"-i",f.path("metadata-clean.wav"),"-c:a","copy","-metadata","comment="+multiline});
    // Matroska supports arbitrary keys, including a newline before a forged prefix.
    f.generate("metadata-key.mka",{"-i",f.path("metadata-clean.wav"),"-c:a","copy","-metadata","key\n"+marker+"=untrusted"});
    std::string baselinePcm;
    json baseline;
    bool correct = true;
    for (const char* name : {"metadata-clean.wav","metadata-single.wav","metadata-multiline.mka","metadata-key.mka"}) {
        const auto decoded = Subprocess::run({FFMPEGPP_TEST_FFMPEG,"-v","error","-nostdin","-i",f.path(name),"-map","0:a:0","-f","s16le","-"},20);
        require(decoded.exit_code==0 && decoded.stdout_output.size()==192000,"metadata fixture must decode to 96000 samples");
        if (baselinePcm.empty()) baselinePcm=decoded.stdout_output;
        require(decoded.stdout_output==baselinePcm,"metadata fixture changed PCM");
        json measured;
        for (const char* analyzer : {"loudness","silence"}) measured[analyzer]=run(params(f.path(name),analyzer));
        std::cout << "metadata regression " << name << ": " << measured.dump() << std::endl;
        if (baseline.is_null()) baseline=measured;
        correct = correct && measured==baseline;
        for (const char* analyzer : {"loudness","silence"})
            correct = correct && measured.at(analyzer).at("status")=="ok" && measured.at(analyzer).at("data").at("duration_seconds")==2;
        const auto& trim=measured.at("silence").at("data");
        correct = correct && std::abs(trim.at("trim_end_seconds").get<double>()-1)<=1.0/48000 &&
            std::abs(trim.at("trailing_silence_seconds").get<double>()-1)<=1.0/48000;
    }
    require(correct,"metadata changed true duration or trailing silence: expected D2/R1/trailing1");
}
void realMedia(Fixture& f) {
    auto caps=pluginAnalysisCapabilities();
    require(caps.is_object() && caps.at("analyzers").size()==3,"real capability probes must support all three analyzers");
    f.generate("tone.wav",{"-f","lavfi","-i","sine=frequency=400:sample_rate=48000:duration=3","-c:a","pcm_s16le"});
    f.generate("silence.wav",{"-f","lavfi","-i","anullsrc=r=48000:cl=stereo","-t","3","-c:a","pcm_s16le"});
    f.generate("edges.wav",{"-f","lavfi","-i",R"(aevalsrc=if(between(t\,1\,2)+between(t\,3\,4)\,0.2*sin(2*PI*400*t)\,0):s=48000:d=5)","-c:a","pcm_s16le"});
    f.generate("stereo.wav",{"-f","lavfi","-i","aevalsrc=0|0.2*sin(2*PI*400*t):s=48000:d=3","-c:a","pcm_s16le"});
    f.generate("bars.mkv",{"-f","lavfi","-i","color=c=white:s=256x160:r=10:d=4,pad=320:240:32:40:black","-c:v","ffv1"});
    f.generate("plain.mkv",{"-f","lavfi","-i","color=c=white:s=320x240:r=10:d=4","-c:v","ffv1"});
    f.generate("black.mkv",{"-f","lavfi","-i","color=c=black:s=320x240:r=10:d=4","-c:v","ffv1"});
    f.generate("single.mkv",{"-f","lavfi","-i","color=c=white:s=256x160:r=1:d=1,pad=320:240:32:40:black","-frames:v","1","-c:v","ffv1"});
    f.generate("audio-offset.mkv",{"-f","lavfi","-i","sine=frequency=400:sample_rate=48000:duration=3","-output_ts_offset","7","-c:a","pcm_s16le"});
    f.generate("multi.mka",{"-f","lavfi","-i","anullsrc=r=48000:cl=mono","-f","lavfi","-i","sine=frequency=400:sample_rate=48000:duration=3","-map","0:a","-map","1:a","-t","3","-c:a","pcm_s16le"});
    const auto help=Subprocess::run({FFMPEGPP_TEST_FFMPEG,"-hide_banner","-h","full"},20);
    require(help.exit_code==0 && !help.output_truncated,"FFmpeg option discovery failed");
    if (help.stdout_output.find("-display_rotation")!=std::string::npos) {
        f.generate("rotate.mp4",{"-display_rotation","90","-f","lavfi","-i","color=c=white:s=256x160:r=10:d=4,pad=320:240:32:40:black","-c:v","mpeg4"});
    } else {
        // FFmpeg 4.4 stores rotation through remuxed metadata; newer FFmpeg
        // uses -display_rotation and no longer writes this metadata as a matrix.
        f.generate("unrotated.mp4",{"-f","lavfi","-i","color=c=white:s=256x160:r=10:d=4,pad=320:240:32:40:black","-c:v","mpeg4"});
        f.generate("rotate.mp4",{"-i",f.path("unrotated.mp4"),"-c","copy","-metadata:s:v:0","rotate=90"});
    }
    f.generate("image.png",{"-f","lavfi","-i","color=c=white:s=320x240","-frames:v","1"});
    f.generate("offset.mkv",{"-f","lavfi","-i","color=c=white:s=256x160:r=10:d=4,pad=320:240:32:40:black","-output_ts_offset","7","-c:v","ffv1"});
    f.generate("same-frame.wav",{"-f","lavfi","-i",R"(aevalsrc=if(lt(t\,0.25)\,0\,0.2*sin(2*PI*440*t)):s=48000:d=1)","-c:a","pcm_s16le"});
    const auto sameFrame=run(params(f.path("same-frame.wav"),"silence"));
    near(sameFrame.at("data").at("trim_start_seconds"),0.25,2.0/48000,"minimum silence start/end in one metadata frame");
    for (const int rate : {8000,44100,384000}) {
        const auto name="rate-"+std::to_string(rate)+".wav";
        f.generate(name.c_str(),{"-f","lavfi","-i","anullsrc=r="+std::to_string(rate)+":cl=mono:d=2","-c:a","pcm_s16le"});
        const auto silence=run(params(f.path(name.c_str()),"silence"));
        require(silence.at("status")=="all_silent" && silence.at("data").at("duration_seconds")==2,"sample-rate/time-base and EOF integrity");
    }
    auto loud=run(params(f.path("tone.wav"),"loudness"));
    require(loud.at("status")=="ok","real loudnorm result: "+loud.dump());
    near(loud.at("data").at("duration_seconds"),3,1.0/48000,"decoded loudness duration");
    require(loud.at("data").at("input_i").get<double>() < -10,"loudnorm measured actual signal");
    auto offsetAudio=run(params(f.path("audio-offset.mkv"),"loudness"));
    near(offsetAudio.at("data").at("duration_seconds"),3,1.0/48000,"audio origin normalized to decoded samples");
    auto multi=params(f.path("multi.mka"),"loudness");multi["analysis"]["stream"]["index"]=1;
    require(run(multi).at("status")=="ok","typed stream index selects second audio");
    multi["analysis"]["stream"]["index"]=0;
    require(run(multi).at("reason")=="non_finite_measurement","typed stream index selects silent first audio");
    auto no=run(params(f.path("silence.wav"),"loudness"));
    require(no.at("status")=="no_result" && no.at("reason")=="non_finite_measurement","silent loudnorm no_result");
    auto trim=run(params(f.path("edges.wav"),"silence"));
    require(trim.at("status")=="ok","silence edges result: "+trim.dump());
    near(trim.at("data").at("trim_start_seconds"),1,0.001,"leading silence edge");
    near(trim.at("data").at("trim_end_seconds"),4,0.001,"trailing silence edge");
    auto full=run(params(f.path("silence.wav"),"silence"));
    require(full.at("status")=="all_silent","real all-silent detection");
    for (const char* file:{"tone.wav","stereo.wav"}) {
        auto p=run(params(f.path(file),"silence"));
        require(p.at("data").at("leading_silence_seconds")==0 && p.at("data").at("trailing_silence_seconds")==0,"joint channel silence semantics");
    }
    for (const char* file:{"bars.mkv","offset.mkv"}) {
        auto p=run(params(f.path(file),"crop"));
        require(p.at("status")=="ok","real crop result: "+p.dump());
        const auto d=p.at("data");
        require(d.at("x")==32 && d.at("y")==40 && d.at("w")==256 && d.at("h")==160 && d.at("samples_valid")==6,"real crop union and seek points");
    }
    auto rotated=run(params(f.path("rotate.mp4"),"crop"));
    require(rotated.at("status")=="ok" && rotated.at("data").at("width")==240 && rotated.at("data").at("height")==320 &&
            rotated.at("data").at("x")==40 && rotated.at("data").at("y")==32 && rotated.at("data").at("w")==160 && rotated.at("data").at("h")==256,
            "crop dimensions are default autorotate dimensions: "+rotated.dump());
    require(run(params(f.path("single.mkv"),"crop")).at("reason")=="insufficient_samples","single-frame sample PTS deduplication");
    require(run(params(f.path("plain.mkv"),"crop")).at("reason")=="no_black_borders","no-border fallback");
    require(run(params(f.path("black.mkv"),"crop")).at("reason")=="insufficient_samples","black sample fallback");
    expect("analysis_unsupported_media_type",[&]{run(params(f.path("image.png"),"crop"));});
    {std::ofstream out(f.path("playlist.m3u8"));out<<"#EXTM3U\n#EXTINF:3,\nhttp://127.0.0.1/forbidden\n";}
    expect("analysis_failed",[&]{run(params(f.path("playlist.m3u8"),"loudness"));});
    auto missing=params(f.path("tone.wav"),"silence");missing["analysis"]["stream"]["index"]=1;
    expect("analysis_stream_missing",[&]{run(missing);});
    auto noAudio=params(f.path("bars.mkv"),"loudness");noAudio["input_type"]="video";
    expect("analysis_stream_missing",[&]{run(noAudio);});
    for (const char* bad:{"missing.wav","../tone.wav","http://bad/input.wav","%d.wav","bad\n.wav"})
        expect("analysis_invalid_input",[&]{run(params(f.path(bad),"silence"));});
    {std::ofstream out(f.path("bad.wav"));out<<"broken bytes";}
    expect("analysis_failed",[&]{run(params(f.path("bad.wav"),"silence"));});
    auto shortDeadline=params(f.path("tone.wav"),"loudness");shortDeadline["timeout_ms"]=1;
    expect("analysis_timeout",[&]{run(shortDeadline);});
    auto old=pluginAnalysisAdmission();old.received-=std::chrono::seconds(121);
    expect("analysis_timeout",[&]{runPluginAnalysis(params(f.path("tone.wav"),"loudness"),{},old);});
    expect("cancelled",[&]{runPluginAnalysis(params(f.path("tone.wav"),"loudness"),[]{return true;},pluginAnalysisAdmission());});
    std::cout << "real loudness/silence/crop, nonzero PTS, missing/corrupt input, queue and wall limits passed\n";
}
void boundedProcess() {
    ProcessStreamLimits limits;limits.max_total_bytes=4096;limits.max_line_bytes=100;limits.max_stdout_bytes=1024;
    const auto p=Subprocess::runWithProgress({FFMPEGPP_TEST_FFMPEG,"-v","debug","-f","lavfi","-i","sine=duration=4","-f","null","-"},[](const std::string&){},{},0,&limits);
    require(p.output_truncated && p.exit_code!=0,"combined capture overflow stops child");
    std::cout << "bounded combined process capture passed\n";
}
} // namespace

// Link the production input validation and analysis directly. Ordinary media
// transform execution/probe are unreachable in analysis and deliberately fail.
namespace ffmpegpp {
std::string getFFmpegPath(){return ffmpegTool;}
std::string getFFprobePath(){return ffprobeTool;}
ProbeResult probeFile(const std::string&,const std::function<bool()>&){throw std::runtime_error("unbounded probe used");}
bool runFFmpegProcessValidated(const std::string&, const std::vector<std::string>&, const CancelCheck&,
                               const std::string&, bool, int, std::uint64_t, bool, bool, const OutputValidator&) {
    throw std::runtime_error("output transform used");
}
void JsonWriter::send(const json&){}
void JsonWriter::reply(const std::string&,bool,const json&,const std::string&){}
}
int main() try {
    requestAndParsers();sourceBoundaries();legacyLogRecords();Fixture fixture;metadataRegression(fixture);realMedia(fixture);boundedProcess();return 0;
} catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
