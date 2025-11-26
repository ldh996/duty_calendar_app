import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:flutter_media_store/flutter_media_store.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:intl/intl.dart';

void main() {
  runApp(MaterialApp(home: DutyCalendarPage()));
}

class DutyCalendarPage extends StatefulWidget {
  @override
  State<DutyCalendarPage> createState() => _DutyCalendarPageState();
}

class _DutyCalendarPageState extends State<DutyCalendarPage> {
  bool loading = false;
  img.Image? template;
  Uint8List? calendarBytes;

  // 년도 및 월 입력
  int year = DateTime.now().year;
  int month = DateTime.now().month;

  // 조절 가능한 변수
  double startX = 0.0;
  double endX = 0.0;
  double cellWidth = 0.0;
  int daysInMonth = 0;

  // 텍스트 컨트롤러
  final yearController = TextEditingController();
  final monthController = TextEditingController();

  void setCellDimensions() {
    if (daysInMonth == 30) {
      startX = 46.0;
      endX = 100.0;
      cellWidth = 27.0;
    } else if (daysInMonth == 31) {
      startX = 45.0;
      endX = 100.0;
      cellWidth = 26.0;
    } else {
      startX = 45.0;
      endX = 100.0;
      cellWidth = 27.0;
    }
  }

  @override
  void initState() {
    super.initState();
    yearController.text = year.toString();
    monthController.text = month.toString();
    updateDates();
    loadTemplateImage();
  }

  void updateDates() {
    try {
      year = int.parse(yearController.text);
      month = int.parse(monthController.text);
      daysInMonth = DateTime(year, month + 1, 0).day;
      setCellDimensions();
    } catch (e) {
      // 입력 오류 처리
      print('Invalid date input: $e');
    }
    setState(() {}); // 날짜 변경 시 UI 업데이트
  }

  Future<void> loadTemplateImage() async {
    final data = await rootBundle.load('assets/seo.png'); // 템플릿 이미지
    template = img.decodeImage(data.buffer.asUint8List());
    setState(() {});
  }

  Future<void> pickImage() async {
    if (template == null) return;

    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      await processImage(await pickedFile.readAsBytes(), template!);
    }
  }

  Future<void> processImage(Uint8List targetBytes, img.Image template) async {
    setState(() {
      loading = true;
      calendarBytes = null;
    });

    final target = img.decodeImage(targetBytes)!;
    final match = await findTemplateMatchAsync(target, template);

    // 템플릿 위치 기반으로 행 잘라내기
    int yMin = match.y.toInt() - 10;
    int yMax = match.y.toInt() + template.height + 10;
    yMin = yMin.clamp(0, target.height);
    yMax = yMax.clamp(0, target.height);
    if (yMax <= yMin) yMax = (yMin + template.height).clamp(0, target.height);

    final rowImg = img.copyCrop(target, x: 0, y: yMin, width: target.width, height: yMax - yMin);

    // 셀 분할 (수정된 부분)
    List<img.Image> cells = [];
    int x1 = (match.x.toInt() + startX.toInt());
    for (int i = 0; i < daysInMonth; i++) {
      int x2 = x1 + cellWidth.toInt();
      if (x2 > rowImg.width) x2 = rowImg.width;
      final cellImg = img.copyCrop(rowImg, x: x1, y: 0, width: x2 - x1, height: rowImg.height);
      cells.add(cellImg);
      x1 = x2;
    }

    // ✅ 달력 레이아웃 생성
    final weeks = generateCalendar(year, month);
    final cols = 7;
    final rows = weeks.length;
    final calCellWidth = 100;
    final calCellHeight = 80;
    final gap = 20;

    final canvasWidth = cols * (calCellWidth + gap) + gap;
    final canvasHeight = rows * (calCellHeight + gap) + 200; // 헤더 공간
    final calendarImg = img.Image(width: canvasWidth, height: canvasHeight);
    img.fill(calendarImg, color: img.ColorRgb8(255, 255, 255));

    // 제목
    img.drawString(calendarImg, 'Baby $year년 $month월 Duty',
        x: gap, y: 20, font: img.arial24, color: img.ColorRgb8(0, 0, 0));

    // 요일 헤더
    final headers = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    for (int i = 0; i < headers.length; i++) {
      img.drawString(calendarImg, headers[i],
          x: gap + i * (calCellWidth + gap), y: 60, font: img.arial14, color: img.ColorRgb8(0, 0, 0));
    }

    // 날짜 + 셀 이미지
    int dayIndex = 0;
    for (int row = 0; row < weeks.length; row++) {
      for (int col = 0; col < weeks[row].length; col++) {
        int day = weeks[row][col];
        if (day != 0 && dayIndex < cells.length) {
          int x = gap + col * (calCellWidth + gap);
          int y = 100 + row * (calCellHeight + gap);
          img.drawString(calendarImg, '$day',
              x: x, y: y, font: img.arial14, color: img.ColorRgb8(0, 0, 0));
          img.compositeImage(
              calendarImg,
              img.copyResize(cells[dayIndex], width: calCellWidth, height: calCellHeight),
              dstX: x,
              dstY: y + 20);
          dayIndex++;
        }
      }
    }

    calendarBytes = Uint8List.fromList(img.encodePng(calendarImg));

    setState(() {
      loading = false;
    });
  }

  Future<img.Point> findTemplateMatchAsync(img.Image target, img.Image template) async {
    final receivePort = ReceivePort();
    await Isolate.spawn(_matchIsolate, [receivePort.sendPort, target, template]);
    return await receivePort.first as img.Point;
  }

  static void _matchIsolate(List args) {
    SendPort sendPort = args[0];
    img.Image target = args[1];
    img.Image template = args[2];

    double bestScore = double.infinity;
    img.Point? bestPoint;

    for (int y = 0; y <= target.height - template.height; y++) {
      for (int x = 0; x <= target.width - template.width; x++) {
        double score = 0;
        for (int ty = 0; ty < template.height; ty++) {
          for (int tx = 0; tx < template.width; tx++) {
            var targetPixel = target.getPixel(x + tx, y + ty);
            var templatePixel = template.getPixel(tx, ty);
            score += (targetPixel.r - templatePixel.r).abs() +
                (targetPixel.g - templatePixel.g).abs() +
                (targetPixel.b - templatePixel.b).abs();
          }
        }
        if (score < bestScore) {
          bestScore = score;
          bestPoint = img.Point(x, y);
        }
      }
    }
    sendPort.send(bestPoint ?? img.Point(0, 0));
  }

  List<List<int>> generateCalendar(int year, int month) {
    DateTime firstDay = DateTime(year, month, 1);
    int weekday = firstDay.weekday % 7;
    int daysInMonth = DateTime(year, month + 1, 0).day;

    List<List<int>> weeks = [];
    List<int> week = List.filled(7, 0);
    int day = 1;

    for (int i = weekday; i < 7; i++) week[i] = day++;
    weeks.add(week);

    while (day <= daysInMonth) {
      week = List.filled(7, 0);
      for (int i = 0; i < 7 && day <= daysInMonth; i++) week[i] = day++;
      weeks.add(week);
    }
    return weeks;
  }

  Future<void> saveToGallery() async {
    if (calendarBytes == null) return;

    bool granted = false;

    if (Platform.isAndroid) {
      var photoStatus = await Permission.photos.status;
      var storageStatus = await Permission.storage.status;
      var manageStatus = await Permission.manageExternalStorage.status;

      if (photoStatus.isGranted || storageStatus.isGranted || manageStatus.isGranted) {
        granted = true;
      } else {
        var photoReq = await Permission.photos.request();
        var storageReq = await Permission.storage.request();
        var manageReq = await Permission.manageExternalStorage.request();
        if (photoReq.isGranted || storageReq.isGranted || manageReq.isGranted) granted = true;
      }
    } else if (Platform.isIOS) {
      var iosStatus = await Permission.photos.request();
      if (iosStatus.isGranted) granted = true;
    }

    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장 권한이 필요합니다.')),
      );
      return;
    }

    String fileName = "duty_calendar_${DateFormat('yyyy_MM_dd_HH_mm').format(DateTime.now())}.png";

    final mediaStore = FlutterMediaStore();
    await mediaStore.saveFile(
      fileData: calendarBytes!,
      fileName: fileName,
      folderName: "DutyCalendar",
      rootFolderName: "Pictures",
      mimeType: "image/png",
      onSuccess: (filePath, uri) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장 완료: $filePath')),
        );
      },
      onError: (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장 실패: $error')),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('아가의 듀티표 생성기')),
      body: SafeArea( // Changed here
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start, // Changed here
          children: [
            Text("날짜를 설정하지 않으면 현재 날짜를 기준으로 생성합니다.\n 생성 버튼을 눌러서, 듀티표를 업로드 해주세요"),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      controller: yearController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: '년도'),
                    ),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: monthController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: '월'),
                    ),
                  ),
                ],
              ),
            ),
            ElevatedButton(
              onPressed: () {
                updateDates();
              },
              child: Text('설정'),
            ),
            ElevatedButton(
              onPressed: pickImage,
              child: Text('생성'),
            ),
            loading
                ? Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 20),
                      Text('아가의 듀티표를 만드는 중\n주으니 인내심 테스트 하기'),
                    ],
                  )
                : calendarBytes == null
                    ? Text(' ')
                    : InteractiveViewer(child: Image.memory(calendarBytes!, fit: BoxFit.contain)),
          ],
        ),
      ),
      floatingActionButton: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FloatingActionButton(onPressed: saveToGallery, child: Icon(Icons.save)),
        ],
      ),
    );
  }
}