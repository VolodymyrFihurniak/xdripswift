// Stand-ins around Glucy's (Juggluco's) unchanged LibreView code, so it can run on the host.
// run.py extracts `unalf`, `libreviewHistorAlg` and `librehistory` from a Glucy clone into
// glucy_extract.hpp and includes managedlibre3history.hpp unchanged.
//
// Input on stdin, one command per line:
//   serial2 <serial>                  record number base of a Libre 2 serial (chars 1.., shift 14)
//   serial3 <serial>                  record number base of a Libre 3 serial (shift 19)
//   hist2 <notsend> <n> (<id> <t> <mgdl>)*n
//   hist3 <activation> <newest> <from> <n> (<lifeCount> <mgdl>)*n
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <ctype.h>
#include <iostream>
#include <map>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#define NOLOG 1
#define LOGGER(...) ((void)0)
#define LOGAR(...) ((void)0)

struct ScanData {
  int id;
  uint32_t t;
  int mgdl;
  bool valid(int = 0) const { return mgdl > 0; }
  int getmgdL() const { return mgdl; }
  uint32_t gettime() const { return t; }
  bool hasResolvedGlucose() const { return false; }
};

struct sensorname_t {
  std::string name;
  const char *data() const { return name.data(); }
  size_t size() const { return name.size(); }
};

struct Info {
  int libreviewnotsend = 0;
  bool sendsensorstart = false;
};

struct SensorGlucoseData {
  std::vector<ScanData> stream;
  Info info;
  sensorname_t name{"0M00009DHCR"};
  Info *getinfo() { return &info; }
  const sensorname_t *shortsensorname() const { return &name; }
  std::span<const ScanData> getPolldata() const { return {stream.data(), stream.size()}; }
  const ScanData *firstnotless(std::span<const ScanData> data, uint32_t starttime) const {
    for (const auto &el : data)
      if (el.t >= starttime)
        return &el;
    return data.data() + data.size();
  }
  uint32_t getstarttime() const { return 0; }
  int getRawForPoll(const ScanData *) const { return 0; }
};

struct LibreHistEl {
  uint32_t ti;
  int16_t mgdL;
  uint16_t id;
};

struct LibreHist {
  int64_t histor;
  LibreHistEl *list;
  int size;
  uint32_t starttime;
  int msec;
  uint32_t notsend;
  uint32_t notsendHistory;
  bool sendstart;
};

static uint32_t libreviewCutoff(const SensorGlucoseData *) { return UINT32_MAX; }
static int libreviewExportedMgdl(const SensorGlucoseData *, uint32_t, int mgdl, int) { return mgdl; }
static int libreviewExportedMgdl(const SensorGlucoseData *, uint32_t, int mgdl, int, bool) { return mgdl; }

#include "glucy_extract.hpp"

#include "managedlibre3history.hpp"

int64_t libreviewHistor(const sensorname_t *sensorid) {
  return libreviewHistorAlg(sensorid, 1, 14);
}

int main() {
  std::string command;
  while (std::cin >> command) {
    if (command == "serial2" || command == "serial3") {
      sensorname_t name;
      std::cin >> name.name;
      const int64_t value = command == "serial2" ? libreviewHistorAlg(&name, 1, 14)
                                                 : libreviewHistorAlg(&name, 0, 19);
      std::printf("%lld\n", static_cast<long long>(value));
    } else if (command == "hist2") {
      SensorGlucoseData sensor;
      int notsend, n;
      std::cin >> notsend >> n;
      sensor.stream.resize(n);
      for (auto &el : sensor.stream)
        std::cin >> el.id >> el.t >> el.mgdl;
      sensor.info.libreviewnotsend = notsend;
      const LibreHist result = librehistory(&sensor, 0, 0);
      std::printf("notsend %u entries", result.notsend);
      for (int i = 0; i < result.size; i++)
        std::printf(" %u,%u,%d", static_cast<unsigned>(result.list[i].id), result.list[i].ti, result.list[i].mgdL);
      std::printf("\n");
      delete[] result.list;
    } else if (command == "hist3") {
      uint32_t activation, newest;
      int from, n;
      std::cin >> activation >> newest >> from >> n;
      std::map<int, int> minutes;
      for (int i = 0; i < n; i++) {
        int lifeCount, mgdl;
        std::cin >> lifeCount >> mgdl;
        minutes[lifeCount] = mgdl;
      }
      std::vector<std::pair<int, int>> emitted;
      const int end = managed_libre3_history::endSlot(activation, newest);
      const int next = managed_libre3_history::collect(
          from, end, activation, newest,
          [&](int lifeCount) -> const int * {
            const auto found = minutes.find(lifeCount);
            return found == minutes.end() ? nullptr : &found->second;
          },
          [&](int lifeCount, const int *mgdl) { emitted.emplace_back(lifeCount, *mgdl); });
      std::printf("next %d end %d entries", next, end);
      for (const auto &entry : emitted)
        std::printf(" %d,%d", entry.first, entry.second);
      std::printf("\n");
    }
  }
}
