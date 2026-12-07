;; ============================================================
;; ts_SchSamePairs
;;   두 라이브러리(A, B)에서 셀 이름이 같고 schematic 인스턴스 구성이
;;   동일한 pair를 찾아 결과를 파일에 저장 (읽기 전용, 수정 없음)
;;
;; 비교 기준
;;   - 최상위 비교 대상: 이름이 cellPrefix(기본 "C")로 시작하는 셀만
;;     (하위셀은 이름과 상관없이 끝까지 내려가서 비교)
;;   - pin / net / 좌표 / 인스턴스 이름은 무시
;;   - 인스턴스 master 종류 + 개수 + 저장된 prop(파라미터) 값만 비교
;;   - PDK lib 인스턴스 : "lib/cell{prop...}" 로 비교 (leaf)
;;   - 그 외 schematic 있는 하위셀 : 재귀로 내려가 내용 서명(ID)으로 비교
;;     (하위셀 lib/셀 이름이 달라도 내용이 같으면 동일)
;;   - excludeLibs(기본 basic) 인스턴스는 제외 (pin, noConn, vdd/gnd 등)
;;   - I0<3:0> 은 4개로 셈, m 값은 prop로 그대로 비교
;;   - prop 값은 저장된 그대로 비교 ("1u" vs "1e-06" 은 다름)
;;
;; 출력
;;   CIW  : 사전 점검, 대상 셀 수, step 쌍마다 진행 개수 1줄,
;;          [ERROR]/[WARN]/판정불가 (셀 이름 포함), 마지막 [전체] 요약
;;   파일 : 위 내용 + 셀별 동일/다름 결과 + 동일 pair 목록
;;
;; 사용 예
;;   ts_SchSamePairs("PRJ_A" "PRJ_B")
;;   ts_SchSamePairs("PRJ_A" "PRJ_B" ?pdkLibs list("tsmcN5") ?step 1000)
;; ============================================================

procedure(ts_SchSamePairs(libA libB
                          @key (pdkLibs     list("PDK_LIB_NAME"))  ; <== PDK 라이브러리 이름
                               (cellPrefix  "C")                   ; <== 비교할 셀 이름 접두사 (대소문자 구분)
                               (excludeLibs list("basic"))
                               (viewName    "schematic")
                               (outFile     "./ts_SchSamePairs.txt")
                               (step        500))                  ; <== 진행 표시 간격 (쌍)
  prog((missing port ctx tblA tblB nA nB common onlyA onlyB
        nSame nDiff nErr sameList res idx total nPre)

    ;; ---------- 0. 사전 점검 ----------
    missing = setof(f '(dbOpenCellViewByType dbClose ddGetObj rexMatchp
                        rexSubstitute parseString buildString makeTable
                        outfile fprintf atoi strncmp)
                    !isCallable(f))
    when(missing
      printf("[ERROR] 필요한 함수 없음: %L\n" missing)
      return(nil))
    unless(ddGetObj(libA)
      printf("[ERROR] 라이브러리 없음: %s\n" libA)
      return(nil))
    unless(ddGetObj(libB)
      printf("[ERROR] 라이브러리 없음: %s\n" libB)
      return(nil))
    foreach(p pdkLibs
      unless(ddGetObj(p)
        printf("[WARN] PDK 라이브러리 없음(이름 확인): %s\n" p)))
    port = outfile(outFile "w")
    unless(port
      printf("[ERROR] 결과 파일 열기 실패: %s\n" outFile)
      return(nil))
    printf("[S0] 사전 점검 OK (함수/라이브러리/결과 파일)\n")

    ctx = list(nil
               'pdk    pdkLibs
               'excl   excludeLibs
               'view   viewName
               'port   port
               'cache  makeTable("cache" nil)  ; "lib/cell" -> id / 'busy / 'err
               'sig    makeTable("sig" nil)    ; 서명 문자열 -> id
               'cnt    makeTable("cnt" nil)    ; id -> entry 개수 테이블
               'names  makeTable("names" nil)  ; id -> 처음 본 "lib/cell"
               'nextId 0)

    ;; ---------- 1. 비교 대상 셀 (cellPrefix 로 시작 + view 있음) ----------
    ;; 셀 이름 -> t 테이블로 모은 뒤 테이블 조회로 공통/한쪽만 구분 (member 반복 X)
    nPre = strlen(cellPrefix)
    tblA = makeTable("cellsA" nil)
    tblB = makeTable("cellsB" nil)
    nA = 0  nB = 0
    foreach(c ddGetObj(libA)~>cells
      when(strncmp(c~>name cellPrefix nPre) == 0 && member(viewName c~>views~>name)
        tblA[c~>name] = t
        nA = nA + 1))
    foreach(c ddGetObj(libB)~>cells
      when(strncmp(c~>name cellPrefix nPre) == 0 && member(viewName c~>views~>name)
        tblB[c~>name] = t
        nB = nB + 1))
    common = nil  onlyA = 0  onlyB = 0
    foreach(name tblA
      if(tblB[name]
         then common = cons(name common)
         else onlyA = onlyA + 1))
    foreach(name tblB
      unless(tblA[name]
        onlyB = onlyB + 1))
    common = sort(common 'alphalessp)

    ts_SchLog(port "==== ts_SchSamePairs  A=%s  B=%s  view=%s  prefix=%s ====\n"
              libA libB viewName cellPrefix)
    ts_SchLog(port "PDK libs: %L / 제외 libs: %L\n" pdkLibs excludeLibs)
    ts_SchLog(port "[S1] '%s*' 셀: A %d개 / B %d개 / 공통 %d / A에만 %d / B에만 %d\n"
              cellPrefix nA nB length(common) onlyA onlyB)

    ;; ---------- 2. pair 비교 ----------
    nSame = 0  nDiff = 0  nErr = 0  sameList = nil
    idx = 0  total = length(common)
    foreach(cell common
      idx = idx + 1
      res = errset(
        let((idA idB)
          idA = ts_SchSig(libA cell ctx)
          idB = ts_SchSig(libB cell ctx)
          cond(
            ((!idA || !idB)
             nErr = nErr + 1
             ts_SchLog(port "[%s] 판정불가 (A=%s B=%s)\n" cell
                       if(idA "OK" "ERR") if(idB "OK" "ERR")))
            ((idA == idB)
             nSame = nSame + 1
             sameList = cons(cell sameList)
             fprintf(port "[%s] 동일\n" cell))                       ; 파일에만
            (t
             nDiff = nDiff + 1
             fprintf(port "[%s] 다름: %s\n" cell ts_SchDiffReason(idA idB ctx))))  ; 파일에만
          t))
      unless(res
        nErr = nErr + 1
        ts_SchLog(port "[%s] [ERROR] %L\n" cell errset.errset))
      when(mod(idx step) == 0 || idx == total
        ts_SchLog(port "[S2 %d/%d] 동일 %d / 다름 %d / 판정불가 %d\n"
                  idx total nSame nDiff nErr)))

    ;; ---------- 3. 요약 ----------
    fprintf(port "\n==== 동일 pair 목록 (%d) ====\n" nSame)
    foreach(cell reverse(sameList)
      fprintf(port "%s/%s  <->  %s/%s\n" libA cell libB cell))
    ts_SchLog(port "\n[전체] 공통 셀 %d쌍 / 동일 %d / 다름 %d / 판정불가 %d / A에만 %d / B에만 %d\n"
              length(common) nSame nDiff nErr onlyA onlyB)
    close(port)
    printf("결과 파일: %s\n" outFile)
    return(reverse(sameList))))

;; ------------------------------------------------------------
;; 유틸 함수
;; ------------------------------------------------------------

;; 셀 하나의 내용 서명 ID 반환 (실패 시 nil). 같은 내용이면 같은 ID.
procedure(ts_SchSig(lib cell ctx)
  prog((key st cv cnt ok res lines sigStr id ilib icell n sub entry)
    key = strcat(lib "/" cell)
    st  = ctx->cache[key]
    when(integerp(st) return(st))
    when(st == 'err return(nil))
    when(st == 'busy
      ts_SchLog(ctx->port "  [ERROR] 순환 참조: %s\n" key)
      return(nil))
    ctx->cache[key] = 'busy

    cv = dbOpenCellViewByType(lib cell ctx->view nil "r")
    unless(cv
      ts_SchLog(ctx->port "  [ERROR] 열기 실패: %s/%s\n" key ctx->view)
      ctx->cache[key] = 'err
      return(nil))

    cnt = makeTable("cnt" 0)
    ok  = t
    res = errset(
      foreach(inst cv~>instances
        ilib  = inst~>libName
        icell = inst~>cellName
        unless(member(ilib ctx->excl)
          n = ts_SchInstCount(inst~>name ctx)
          entry = nil
          cond(
            ;; PDK 소자: lib/cell + prop
            (member(ilib ctx->pdk)
             entry = strcat("PDK:" ilib "/" icell ts_SchPropStr(inst)))
            ;; 하위셀: 재귀 (이름 무시, 내용 ID + 인스턴스 prop)
            (ddGetObj(ilib icell ctx->view)
             sub = ts_SchSig(ilib icell ctx)
             if(sub
                then entry = strcat(sprintf(nil "SUB#%d" sub) ts_SchPropStr(inst))
                else ok = nil))
            ;; PDK도 아니고 schematic도 없음: 이름 그대로 비교 (보수적)
            (t
             ts_SchLog(ctx->port "  [WARN] %s 안 %s/%s: PDK 아님 + %s 없음 -> 이름으로 비교\n"
                       key ilib icell ctx->view)
             entry = strcat("LEAF:" ilib "/" icell ts_SchPropStr(inst))))
          when(entry
            cnt[entry] = cnt[entry] + n)))
      t)
    dbClose(cv)

    unless(res
      ts_SchLog(ctx->port "  [ERROR] %s: %L\n" key errset.errset))
    unless(res && ok
      ctx->cache[key] = 'err
      return(nil))

    lines = nil
    foreach(k cnt
      lines = cons(sprintf(nil "%s*%d" k cnt[k]) lines))
    sigStr = buildString(sort(lines 'alphalessp) "\n")
    id = ctx->sig[sigStr]
    unless(id
      ctx->nextId = ctx->nextId + 1
      id = ctx->nextId
      ctx->sig[sigStr] = id
      ctx->cnt[id]     = cnt
      ctx->names[id]   = key)
    ctx->cache[key] = id
    return(id)))

;; 인스턴스 prop을 이름순 "{name=value;...}" 문자열로
procedure(ts_SchPropStr(inst)
  let((props)
    props = sort(copy(inst~>prop)
                 lambda((a b) alphalessp(a~>name b~>name)))
    strcat("{"
           buildString(mapcar(lambda((p) sprintf(nil "%s=%L" p~>name p~>value)) props) ";")
           "}")))

;; I0<3:0> -> 4, I0<0:6:2> -> 4, I0<1,3> -> 2, 일반 이름 -> 1
;; 해석 못 하면 [WARN] 후 1로 처리
procedure(ts_SchInstCount(name ctx)
  prog((body total parts a b st)
    unless(rexMatchp("^[^<]*<\\(.*\\)>$" name) return(1))
    body  = rexSubstitute("\\1")
    total = 0
    foreach(piece parseString(body ",")
      parts = mapcar('atoi parseString(piece ":"))
      a = car(parts)
      b = cadr(parts)
      st = caddr(parts)
      cond(
        ((memq(nil parts) || length(parts) > 3 || (st && st == 0))
         ts_SchLog(ctx->port "  [WARN] 인스턴스 이름 해석 실패, 1개로 셈: %s\n" name)
         return(1))
        ((length(parts) == 1) total = total + 1)
        ((length(parts) == 2) total = total + abs(a - b) + 1)
        (t total = total + abs(a - b) / abs(st) + 1)))
    return(total)))

;; 두 ID의 첫 번째 차이를 한 줄로
procedure(ts_SchDiffReason(idA idB ctx)
  prog((tA tB keys disp sid)
    tA = ctx->cnt[idA]
    tB = ctx->cnt[idB]
    keys = nil
    foreach(k tA keys = cons(k keys))
    foreach(k tB unless(member(k keys) keys = cons(k keys)))
    foreach(k sort(keys 'alphalessp)
      when(tA[k] != tB[k]
        disp = k
        when(rexMatchp("^SUB#" k)
          sid  = atoi(cadr(parseString(k "#{")))
          disp = sprintf(nil "%s (예: %s)" k ctx->names[sid]))
        return(sprintf(nil "%s 개수 A=%d B=%d" disp tA[k] tB[k]))))
    return("차이 위치 못 찾음")))

;; CIW + 파일 동시 출력
procedure(ts_SchLog(port fmt @rest args)
  apply('printf cons(fmt args))
  apply('fprintf cons(port cons(fmt args))))
