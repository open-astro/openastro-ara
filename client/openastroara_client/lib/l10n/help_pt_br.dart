import 'package:flutter/widgets.dart' show Locale;

import 'app_localizations.dart';

/// One help text of `lib/help/registry.dart` in another language.
class HelpWords {
  final String title;
  final String body;

  /// By the same vendor keys as `Help.driverNotes`.
  final Map<String, String> driverNotes;

  const HelpWords({
    required this.title,
    required this.body,
    this.driverNotes = const <String, String>{},
  });
}

/// The help texts in Brazilian Portuguese, by the key of the English entry. An
/// entry that is not here shows in English; `test/help/help_pt_br_test.dart`
/// counts those.
///
/// A button or a page that a text names is written as `${w.its_message}`, so it
/// is always the word on the screen. A name that the app still shows in English
/// (most rows of Settings) stays in English here too, with its meaning beside it.
/// The test lists those names with the file that shows each one, and fails when
/// that file no longer has the English word.
final Map<String, HelpWords> helpPtBr = _helpPtBr(
  lookupAppLocalizations(const Locale('pt', 'BR')),
);

/// A label without its range or unit: "Quadros por ponto (1 a 5)" is "Quadros por ponto".
String _name(String label) => label.replaceFirst(RegExp(r' \(.*$'), '');

Map<String, HelpWords> _helpPtBr(AppLocalizations w) => {
  // ── Conexão ─────────────────────────────────────────────────────────────
  'equipment.alpacabridge.troubleshoot': const HelpWords(
    title: 'AlpacaBridge não detectado?',
    body:
        'O AlpacaBridge é o hub de equipamentos do Ara: câmera, montagem, focalizador e todos os outros '
        'dispositivos ASCOM Alpaca se conectam por ele. Se a busca de equipamentos não encontrar nada, ou se o '
        'assistente de perfil disser que o AlpacaBridge está faltando:\n\n'
        '1. Ele deveria ter sido instalado junto com o Ara Core pelo apt. Se não foi, instale-o no computador '
        'do setup:\n\n'
        '    sudo apt install alpacabridge\n\n'
        '2. Verifique se o serviço está em execução nesse computador:\n\n'
        '    systemctl status alpacabridge\n\n'
        '3. Os dispositivos são procurados pela porta UDP 32227 na sub-rede do SETUP: equipamento em outro '
        'segmento da rede não é encontrado. Se o AlpacaBridge estiver em outro host ou em outra porta, informe o '
        'endereço na tela do AlpacaBridge no assistente.\n\n'
        'Quem usa INDI ou INDIGO se conecta por uma ponte Alpaca, como o AlpacaPi ou o servidor Alpaca -A do '
        'INDIGO Sky.',
  ),
  'eq.auto_connect_on_boot': HelpWords(
    title: 'Conectar sozinho ao ligar',
    body:
        'Define se o Ara se conecta sozinho a este dispositivo quando inicia. Ligado por padrão em todos os '
        'dispositivos. O Ara só tenta um dispositivo que já foi conectado antes; para o guia, ele usa o endereço do '
        'perfil. Um dispositivo que ainda não responde, como uma montagem que entra no Wi-Fi mais tarde, é tentado '
        'de novo até responder.\n\n'
        '**O que acontece ao conectar:**\n\n'
        '* Câmera — só a conexão é aberta\n'
        '* Montagem — o Ara grava nela o seu local e a hora; não move a montagem e não liga o rastreamento\n'
        '* Focalizador e rotador — a posição é lida ao conectar, sem movimento\n'
        '* Roda de filtros — na primeira vez que a roda se conecta depois que o Ara inicia no setup (sozinha ou à '
        'mão), o próprio Ara a leva à posição 0, por convenção o L, a não ser que alguém peça outro filtro antes '
        'ou que "${w.wheelPanelHomeOnConnect}" esteja desligado; numa reconexão posterior, a roda fica onde '
        'está. Alguns drivers também movem a roda ao conectar.\n'
        '* Painel de flat (CoverCalibrator) — a tampa não muda de posição\n'
        '* Guia — o Ara se conecta ao programa do guia\n'
        '* Cúpula — nenhum comando para a janela; se "${w.domePanelFollowMount}" estiver ligado, o Ara pode girar a '
        'cúpula em seguida\n'
        '* Estação meteorológica e monitor de segurança — o Ara começa a ler os dados deles. Se indicarem inseguro, '
        'o Ara age na hora conforme "${w.safetyPanelOnUnsafe}", mesmo sem um plano: por padrão, estaciona a montagem '
        'e depois fecha uma cúpula conectada. Uma estação meteorológica só faz isto com '
        '"${w.weatherPanelTriggers}" ligado\n\n'
        'Desligue em um dispositivo que você quer conectar à mão.',
  ),
  'profile.rig.settle': HelpWords(
    title: _name(w.rigSettleLabel),
    body:
        'Depois de se mover, a montagem ainda balança um pouco. O Ara espera este tempo antes de continuar. '
        'Deixe vazio para o padrão de 5 segundos; com 0 ele não espera.\n\n'
        'Depois de uma virada de meridiano, o Ara usa o tempo definido para a virada.',
  ),
  'profile.rig.rotator_limits': HelpWords(
    title: 'Limites do rotador',
    body:
        'Os cabos da câmera giram com o rotador. Com os dois ângulos definidos, o Ara gira dentro deles, avisa '
        'quando um alvo precisa de um ângulo fora da faixa e para um rotador que gira pelo lado errado.\n\n'
        'São os ângulos do próprio rotador (mecânicos), não o ângulo no céu. A faixa sobe do mínimo ao máximo: '
        '-170 a 170 é quase uma volta inteira, 350 a 10 são 20 graus passando pelo zero.\n\n'
        'O Ara não consegue ver um cabo que já está enrolado, então comece com os cabos livres. Mudar '
        '"${w.rotatorReverseDirection}" muda o sentido dos ângulos: defina os limites de novo depois disso.',
  ),
  'profile.rig.bridge': HelpWords(
    title: w.wizardDiscoveryAddressLabel,
    body:
        'O Ara encontra o AlpacaBridge sozinho, no setup e na rede dele. Informe um endereço só quando ele não '
        'encontrar, por exemplo quando o AlpacaBridge roda em outra rede. Escreva host ou host:porta; sem a '
        'porta, o Ara usa a 6800.\n\n'
        'O Ara consulta este endereço além dos que encontra sozinho, então nada do que ele já achou desaparece.',
  ),
  'timesync.client_gps.enabled': HelpWords(
    title: 'GPS deste computador',
    body:
        'Conecte um GPS USB barato ao computador que roda este app (as portas USB do Pi ficam livres para o '
        'equipamento): o app lê a posição dos satélites e envia ao setup a hora UTC exata do receptor, com '
        'latitude, longitude e elevação. Isso conta como uma sincronização de hora de alta confiança e preenche as '
        'coordenadas do local, que o alinhamento polar e o plate solving usam. O app continua lendo enquanto está '
        'aberto: a cada dois minutos, mais ou menos, até enviar a primeira posição, e depois cerca de uma vez por '
        'hora. Durante a montagem do equipamento e o alinhamento polar você está ao lado dele, então a posição '
        'lida é, na prática, a do setup. Só em computadores; celulares e tablets usam o GPS embutido em '
        '${w.wizardBasicsFillGps}.',
  ),
  'timesync.client_gps.port': const HelpWords(
    title: 'Porta serial do GPS',
    body:
        'Em qual porta serial o GPS está. A maioria aparece como /dev/cu.usbserial-… ou /dev/cu.usbmodem… no Mac, '
        'COM3 (ou parecido) no Windows e /dev/ttyUSB0 ou /dev/ttyACM0 no Linux; a lista mostra essas primeiro. O '
        'GPS fala NMEA a 9600 baud, que é como quase todo receptor vem de fábrica. Se a porta está certa e aparece '
        '"no fix yet" (ainda sem posição), o receptor só não encontrou satélites suficientes: deixe-o com o céu '
        'livre; um receptor frio pode levar alguns minutos.',
  ),

  // ── Perfil ──────────────────────────────────────────────────────────────
  'profile.active.name': HelpWords(
    title: w.wizardBasicsProfileName,
    body:
        'O nome do perfil de equipamento ativo no servidor. Um perfil reúne tudo sobre uma configuração do setup '
        '— dispositivos escolhidos, óptica, armazenamento, regras de segurança — para você manter perfis separados '
        'para telescópios ou câmeras diferentes e alternar entre eles.',
  ),
  'profile.active.available': const HelpWords(
    title: 'Perfis neste servidor',
    body:
        'Todos os perfis de equipamento guardados no servidor conectado. Só um fica ativo por vez; trocar de '
        'perfil reconfigura o setup inteiro (dispositivos, óptica, pastas de armazenamento) com os ajustes daquele '
        'perfil. Crie um perfil novo para cada combinação de equipamento, em vez de ficar editando o mesmo.',
  ),
  'profile.active.metadata': const HelpWords(
    title: 'Detalhes do perfil',
    body:
        'Os registros do perfil ativo: quando foi criado, quando algum ajuste dele mudou pela última vez e o seu ID '
        'único. É esse ID que aparece nos backups e nos logs, e ele ajuda ao relatar um problema ou restaurar um '
        'backup.',
  ),

  // ── Local e céu ─────────────────────────────────────────────────────────
  'safety.site.site_name': HelpWords(
    title: w.wizardBasicsSiteName,
    body:
        'Um nome para este local de observação ("Quintal", "Sítio de céu escuro"). Ele vai para o cabeçalho FITS e '
        'aparece nos registros da sessão, para você distinguir no arquivo os quadros feitos em locais diferentes.',
  ),
  'safety.site.latitude': HelpWords(
    title: w.shellLatitude,
    body:
        'A latitude do seu local de observação em graus decimais (norte positivo, por exemplo 33,45; sul negativo). '
        'Tudo o que calcula onde os objetos estão no SEU céu parte daqui: as curvas de altura dos alvos, a hora da '
        'virada de meridiano, o alinhamento polar. A leitura do GPS de um celular é mais que suficiente.',
  ),
  'safety.site.longitude': HelpWords(
    title: w.shellLongitude,
    body:
        'A longitude do seu local de observação em graus decimais (leste positivo, oeste negativo — quase toda a '
        'América é negativa). Junto com a latitude, ela é a base de todos os cálculos do céu; um erro desloca os '
        'horários da noite inteira (passagens pelo meridiano, crepúsculo) sem quebrar nada visível, então confira o '
        'sinal com atenção.',
  ),
  'safety.site.elevation': HelpWords(
    title: w.shellElevation,
    body:
        'A altura acima do nível do mar, em metros. É usada na correção da refração atmosférica perto do horizonte '
        '— um efeito pequeno, então uma estimativa tirada de um mapa basta.',
  ),
  'safety.site.time_zone': HelpWords(
    title: w.wizardReviewRowTimeZone,
    body:
        'O fuso horário IANA do local (por exemplo America/Sao_Paulo). Ele define o que é "esta noite" e como as '
        'horas locais aparecem; usar o nome da região, e não uma diferença fixa para o UTC, mantém certas as '
        'mudanças de horário de verão.',
  ),
  'safety.site.permanent_pier': HelpWords(
    title: w.shellPermanentPier,
    body:
        'Ligue quando a montagem fica em um pilar fixo e mantém o alinhamento polar de uma noite para outra. O '
        '${w.shellModePreflight} do ${w.shellSimpleMode} então pula a etapa do alinhamento polar. Isso fica salvo '
        'no perfil do local, no setup: todos os aparelhos conectados ao setup mostram o mesmo, e o botão do '
        '${w.shellSimpleMode} é este mesmo ajuste.',
  ),
  'safety.site.use_custom_horizon': const HelpWords(
    title: 'Horizonte medido',
    body:
        'Uma linha de azimute e altura, medida por você, que descreve os obstáculos reais do seu local (árvores, '
        'telhado, a casa do vizinho). Com isto ligado, a visibilidade dos alvos usa essa linha em vez da altura '
        'plana padrão — bem mais preciso para alvos baixos.\n\n'
        'Digite os pontos aqui, com "Add vertex": um ponto para cada obstáculo. Enquanto não houver nenhum ponto, '
        'vale o horizonte plano.',
  ),
  'safety.site.default_horizon_altitude_deg': const HelpWords(
    title: 'Altura padrão do horizonte',
    body:
        'A altura mínima, igual para todos os lados, usada para saber se um alvo está visível quando não há um '
        'horizonte medido. Um alvo que passa abaixo dela é marcado como abaixo do horizonte no assistente de '
        'enquadramento e pulado pela regra de segurança do limite de altura.\n\n'
        '20° é um bom padrão para quintais (cobre quase todas as árvores e telhados de bairro); 0° desliga o '
        'limite; 30° é conservador, para um rastreamento pouco preciso.',
  ),
  'safety.site.horizon_azimuth': const HelpWords(
    title: 'Ponto do horizonte — azimute',
    body:
        'A direção da bússola de um ponto do seu horizonte (0° = norte, 90° = leste, 180° = sul, 270° = oeste). '
        'Adicione um ponto onde uma árvore, um telhado ou um morro tapa o céu; o planejador não agenda alvos atrás '
        'dele.',
  ),
  'safety.site.horizon_altitude': const HelpWords(
    title: 'Ponto do horizonte — altura',
    body:
        'Até que altura, em graus acima do horizonte ideal, o obstáculo chega neste azimute. O planejador trata '
        'tudo abaixo desta linha como invisível do seu local: com uma fileira de árvores de 25° a leste, por '
        'exemplo, os alvos do leste só podem ser agendados depois de passar de 25°.',
  ),
  'safety.site.bortle_class': const HelpWords(
    title: 'Classe Bortle do céu',
    body:
        'Uma escala de 1 a 9 para a escuridão do céu do seu local: 1 é um local escuro excelente e 9 é a poluição '
        'luminosa do centro da cidade (a Via Láctea não aparece). Informe a classe Bortle ou uma leitura SQM, nunca '
        'as duas: a classe define o brilho do céu como 22,0 − 0,5 × (classe − 1) mag/arcsec² (Bortle 1 = 22,0, '
        'Bortle 6 = 19,5, Bortle 9 = 18,0).\n\n'
        '* **1-2**: excelente / local escuro de verdade\n'
        '* **3-4**: rural / transição entre rural e subúrbio\n'
        '* **5-6**: subúrbio / subúrbio claro (a maioria de quem fotografa do quintal)\n'
        '* **7-8**: transição entre subúrbio e cidade / cidade\n'
        '* **9**: centro da cidade — só com filtros de banda estreita\n\n'
        'É usada para estimar a qualidade dos quadros e para sugerir as exposições. Não sabe a sua classe? Procure '
        'em lightpollutionmap.info ou darkskies.org.',
  ),
  'safety.site.sqm_mag_per_arcsec2': HelpWords(
    title: 'Brilho do céu (SQM)',
    body:
        'O brilho do céu MEDIDO no zênite, em mag/arcsec² — com um medidor SQM, com um sensor de céu inteiro ou em '
        'lightpollutionmap.info para o seu local.\n\n'
        'Escolha o SQM em vez da classe Bortle quando tiver uma leitura: o planejamento da exposição (a sugestão de '
        'exposição ideal, o ${w.tonightSkyTitle} e a escolha de filtros) passa a usá-la diretamente. Uma classe Bortle '
        'cobre cerca de meia magnitude, e o fluxo do céu é exponencial na magnitude, então uma leitura real afina '
        'as exposições sugeridas em até ±30%.\n\n'
        'A classe Bortle mostrada é derivada da leitura pela mesma escala do ajuste Bortle '
        '(22,0 − 0,5 × (classe − 1)), arredondada para a classe mais próxima: SQM 22,0 = Bortle 1, 19,5 = Bortle 6, '
        '18,0 = Bortle 9. São válidas leituras de 16 a 22,5.\n\n'
        '* **~16-18**: cidade / subúrbio próximo\n'
        '* **~19-20**: subúrbio\n'
        '* **~21-21,7**: rural (Bortle 3-4)\n'
        '* **~21,8-22,2**: local escuro intocado',
  ),
  'safety.site.typical_seeing_arcsec': const HelpWords(
    title: 'Seeing típico',
    body:
        'A FWHM mediana das estrelas no seu local, em segundos de arco — uma medida da turbulência da '
        'atmosfera.\n\n'
        '* **<1,0″**: excelente (nível de observatório de altitude)\n'
        '* **1,0-2,0″**: muito bom\n'
        '* **2,0-3,0″**: típico de quintal\n'
        '* **3,0-4,0″**: ruim / vento / turbulência de calor\n'
        '* **>4,0″**: muito ruim — em geral impede fotos planetárias ou com distância focal curta\n\n'
        'É a referência para avaliar a qualidade (quadros piores que 2x o seeing típico recebem nota menor sozinhos) '
        'e para os limites de convergência do foco automático.',
  ),
  'safety.site.twilight_definition': const HelpWords(
    title: 'Definição de crepúsculo',
    body:
        'Define quando a "noite" começa e termina para agendar as sequências.\n\n'
        '* **Civil (−6°)**: Sol 6° abaixo do horizonte — o céu ainda está claro e os planetas mais brilhantes já '
        'aparecem. É usado para iniciar a sequência quando pular o crepúsculo está desligado.\n'
        '* **Nautical (−12°)** (náutico): Sol 12° abaixo — dá para ver o horizonte a olho nu; estrelas brilhantes e '
        'aglomerados globulares servem para testes ou grande campo.\n'
        '* **Astronomical (−18°)** (astronômico): Sol 18° abaixo — céu totalmente escuro, a janela para fotografar '
        'céu profundo. É o padrão recomendado.',
  ),
  'safety.site.soft_warning_altitude_deg': HelpWords(
    title: 'Altura do aviso',
    body:
        'Uma marca de aviso, diferente do limite mínimo do horizonte. Alvos abaixo do limite mínimo nunca são '
        'agendados; alvos que esta noite não SOBEM acima desta marca continuam na lista do ${w.tonightSkyTitle}, mas '
        'com uma etiqueta: perto do horizonte você olha através de mais atmosfera, e o seeing e a extinção apagam '
        'detalhe e cor.\n\n'
        '**O padrão é 30°; 0 desliga o aviso.** Ele nunca esconde um alvo nem o rebaixa na lista: só avisa, quem '
        'decide é você.',
  ),
  'safety.site.max_sequence_runtime_min': const HelpWords(
    title: 'Duração máxima da sequência',
    body:
        'Um teto de segurança para o tempo que uma sequência pode ficar em execução, em minutos. Uma execução que '
        'passa do teto é encerrada com calma, como se você mesmo a parasse, e uma notificação explica o motivo.\n\n'
        '**0 (o padrão) quer dizer sem limite.** É um seguro para um setup sem supervisão: um laço travado ou um '
        'plano ambicioso demais não mantém a montagem rastreando até de manhã.',
  ),

  // ── Óptica e câmera ─────────────────────────────────────────────────────
  'imaging.optics.focal_length': HelpWords(
    title: w.wizardReviewRowFocalLength,
    body:
        'A distância focal nativa do seu telescópio em milímetros (antes de qualquer redutor ou Barlow, que têm um '
        'campo próprio abaixo). Junto com o tamanho do pixel, ela define a escala da imagem (arcsec/pixel), da qual '
        'dependem o enquadramento, o plate solving e as contas da guiagem. O valor está escrito no telescópio ou no '
        'manual.',
  ),
  'imaging.optics.reducer': HelpWords(
    title: w.wizardReviewRowReducer,
    body:
        'O fator de ampliação do que fica entre o telescópio e a câmera: 0,8 para um redutor de 0,8×, 2 para uma '
        'Barlow de 2×, 1 para nada. Distância focal efetiva = distância focal nativa × este fator; se ele estiver '
        'errado, toda prévia de campo de visão e toda escala de imagem saem erradas também.',
  ),
  'imaging.optics.aperture': HelpWords(
    title: w.wizardReviewRowAperture,
    body:
        'O diâmetro da objetiva do seu telescópio em milímetros. Com a distância focal, ele dá a razão focal (f/), '
        'que comanda o planejamento da exposição: um sistema f/5 junta luz 4× mais rápido que um f/10. Também está '
        'escrito no telescópio (por exemplo "80/480" = 80 mm de abertura, 480 mm de distância focal).',
  ),
  'imaging.optics.sensor_width': const HelpWords(
    title: 'Largura do sensor',
    body:
        'A largura do sensor da sua câmera em pixels (por exemplo 6248 em uma câmera com o IMX571). Com o tamanho '
        'do pixel e a distância focal, dá o campo de visão real para o enquadramento e os mosaicos. Em geral é '
        'preenchida sozinha quando a câmera se conecta; digite à mão só para planejar sem a câmera.',
  ),
  'imaging.optics.sensor_height': const HelpWords(
    title: 'Altura do sensor',
    body:
        'A altura do sensor da sua câmera em pixels (por exemplo 4176 em uma câmera com o IMX571). Com o tamanho do '
        'pixel e a distância focal, dá o campo de visão real para o enquadramento e os mosaicos.',
  ),
  'imaging.optics.pixel_size': HelpWords(
    title: w.wizardReviewRowPixelSize,
    body:
        'O tamanho físico de um pixel do sensor em micrômetros (µm), por exemplo 3,76 no IMX571. Com a distância '
        'focal, ele define a escala da imagem: escala (″/px) = 206,265 × tamanho do pixel ÷ distância focal. Para '
        'céu profundo, procure ficar entre 1 e 2″/px; o número está na ficha técnica da câmera.',
  ),
  'img.electronics.sensor_name': const HelpWords(
    title: 'Nome do sensor',
    body:
        'O modelo do sensor dentro da sua câmera (por exemplo IMX571 ou IMX533). É só uma etiqueta e não muda nada, '
        'mas ajuda a conferir se os números abaixo são os do seu sensor: os fabricantes sempre publicam o ruído de '
        'leitura e a capacidade do poço para cada modelo de sensor.',
  ),
  'img.electronics.read_noise': HelpWords(
    title: w.wizardReviewRowReadNoise,
    body:
        'Quanto ruído aleatório (em elétrons RMS) a câmera soma cada vez que lê um quadro, no ganho abaixo. O '
        'planejador de exposição usa este valor: com ruído de leitura alto, as exposições precisam ser mais longas '
        'para o fundo do céu encobrir o ruído; com ruído baixo (CMOS modernas em ganho alto), exposições curtas '
        'quase não custam nada. Procure no gráfico de ganho do fabricante e leia o valor no ganho que você usa de '
        'verdade.',
  ),
  'img.electronics.full_well': const HelpWords(
    title: 'Capacidade do poço (full well)',
    body:
        'Quantos elétrons um pixel guarda antes de saturar (virar branco puro), no ganho abaixo. Define quão '
        'brilhante uma estrela pode ficar antes de estourar: um poço maior dá mais faixa dinâmica em uma exposição. '
        'O valor está no gráfico do fabricante e cai quando o ganho sobe — é a troca com o ruído de leitura.',
  ),
  'img.electronics.conversion_gain': const HelpWords(
    title: 'Ganho de conversão',
    body:
        'Quantos elétrons vale um ADU (uma contagem no arquivo da imagem), no ganho abaixo. É a ponte entre os '
        'valores dos pixels nos seus arquivos FITS e a contagem real de fótons: o planejador precisa dele para '
        'converter o fundo do céu medido em elétrons por segundo. No gráfico do fabricante, costuma se chamar '
        '"gain (e-/ADU)".',
  ),
  'img.electronics.gain_reference': const HelpWords(
    title: 'Ganho a que estes valores se referem',
    body:
        'O ganho da câmera em que os três números acima foram medidos. A eletrônica do sensor muda com o ganho — o '
        'ruído de leitura cai, o poço encolhe, o ganho de conversão muda —, então os números só valem em conjunto. '
        'Digite o ganho com que você costuma fotografar e leia os três valores nos gráficos do fabricante nesse '
        'mesmo ganho.',
  ),
  'img.electronics.peak_qe': const HelpWords(
    title: 'Eficiência quântica máxima',
    body:
        'A fração dos fótons que chegam ao sensor e são mesmo detectados, no melhor comprimento de onda dele (0–1, '
        'então 0,8 = 80%). É usada para estimar quanto sinal um alvo entrega em uma exposição. Os fabricantes dão o '
        'valor em porcentagem; uma CMOS moderna retroiluminada fica em geral entre 0,8 e 0,9.',
  ),

  // ── Filtros ─────────────────────────────────────────────────────────────
  'eq.filterset.name': const HelpWords(
    title: 'Nome do filtro',
    body:
        'O nome desta posição da roda de filtros (L, R, G, B, Ha, OIII, SII…). Ele aparece onde quer que um quadro '
        'seja identificado: nomes de arquivo, biblioteca, planejamento. Use um nome curto e sempre igual: ele vai '
        'para o cabeçalho de todos os arquivos FITS, e os programas de empilhamento agrupam os quadros por ele.',
  ),
  'eq.filterset.kind': const HelpWords(
    title: 'Tipo do filtro',
    body:
        'Que tipo de filtro é este: banda larga (L/R/G/B — deixa passar faixas largas do espectro) ou banda '
        'estreita (Ha/OIII/SII — deixa passar poucos nanômetros em torno de uma linha de emissão). O planejador usa '
        'o tipo para calcular o efeito do luar em cada filtro: a banda estreita quase ignora um luar que apagaria '
        'por completo a banda larga.',
  ),
  'eq.filterset.bandwidth': const HelpWords(
    title: 'Largura de banda',
    body:
        'Para filtros de banda estreita: a largura da faixa que o filtro deixa passar, em nanômetros (um filtro '
        '"Ha 7 nm" → 7). Uma faixa mais estreita dá um céu mais escuro e resiste melhor à Lua, mas pede exposições '
        'mais longas. Deixe 0 para usar um padrão adequado ao tipo do filtro.',
  ),
  'eq.filterwheel.slot_labels': const HelpWords(
    title: 'Nomes das posições da roda',
    body:
        'O nome de cada posição física da roda. Quando uma roda de filtros Alpaca se conecta, os nomes que ela '
        'informa substituem estes, então quem manda é a roda: para usar os seus próprios nomes, defina-os no '
        'AlpacaBridge (`filterNames`). Uma posição que a roda deixa sem nome mantém o nome daqui. Sem roda '
        'conectada, as sequências e o planejamento usam estes nomes. Eles aparecem em vários lugares:\n\n'
        '* **Código `\$\$FILTER\$\$` no nome do arquivo** — por exemplo, `M31_L_60s.fits` usa o nome da posição '
        'ativa.\n'
        '* **Campo `FILTER` do cabeçalho FITS** — os programas de empilhamento (DSS, Siril, PixInsight) o leem para '
        'agrupar os quadros por filtro.\n'
        '* **Blocos de exposição por filtro das sequências** — as sequências procuram o filtro pelo nome, então os '
        'nomes daqui precisam ser os mesmos dos seus modelos de sequência.\n'
        '* **Conjuntos de calibração** — os darks e flats correspondentes são encontrados pelo filtro.\n\n'
        '**Convenções** (não obrigatórias):\n'
        '* LRGB mono: `L`, `R`, `G`, `B`\n'
        '* Banda estreita: `Hα` (ou `Ha`), `OIII`, `SII`\n'
        '* Fotométricos: `U`, `B`, `V`, `R`, `I` (Johnson) ou `u`, `g`, `r`, `i`, `z` (SDSS)\n\n'
        'Deixe em branco uma posição vazia ou sem uso.',
  ),
  'eq.filterwheel.manual_filters': HelpWords(
    title: 'Filtros da roda manual',
    body:
        'A **roda de filtros manual** serve para uma gaveta de filtros, um porta-filtro deslizante ou uma roda '
        'girada à mão: não há driver, então estes nomes são os filtros dela, na ordem das posições. Posições em '
        'branco no fim são ignoradas; uma posição em branco no meio aparece como "Filter N", para as outras não '
        'mudarem de lugar.\n\n'
        '**Como funciona uma troca.** Quando uma execução, a captura ou um plate solve precisa de outro filtro, o '
        'Ara pede para você colocá-lo (um aviso na tela e uma notificação) e espera. Troque o filtro e toque em '
        '**"${w.filterSwapIsIn('<nome>')}"**. A execução espera o tempo que for preciso; ela não falha. '
        '**${w.filterSwapCancel}** faz falhar só aquele passo, e as repetições dele valem.\n\n'
        '**Qual filtro está colocado.** O Ara lembra o último filtro que você confirmou, mesmo depois de reiniciar. '
        'Se você trocar à mão sem o Ara pedir, toque no filtro no cartão, para os offsets de foco e o campo '
        '`FILTER` do cabeçalho FITS (nas capturas manuais) continuarem certos.\n\n'
        'Os offsets de foco e os ajustes de foco automático de cada filtro vêm da lista de filtros do perfil.',
  ),
  'eq.filterwheel.home_on_first_connect': const HelpWords(
    title: 'Ir para a posição 0 na primeira conexão',
    body:
        'Na primeira vez que a roda de filtros se conecta depois que o Ara inicia no setup — sozinha ou à mão —, o '
        'Ara a leva à posição 0 (a primeira, por convenção o seu filtro de luminância), para a sessão sempre '
        'começar com um filtro conhecido.\n\n'
        'Isso acontece uma vez a cada início do setup: se a conexão cair e voltar, a roda fica onde está, e uma '
        'troca de filtro pedida antes por você ou por uma sequência sempre vence.\n\n'
        'Desligue se quiser que a roda fique exatamente onde o driver diz que ela está, por exemplo em um setup mono '
        'que vive no Hα. Ligar de novo só vale na próxima vez que o Ara iniciar no setup: uma roda que já se '
        'conectou nesta sessão não é movida por esta mudança.',
  ),
  'eq.filterwheel.use_focus_offsets': const HelpWords(
    title: 'Mover o focalizador pelo offset de cada filtro',
    body:
        'Depois de uma troca de filtro, o Ara move o focalizador pela diferença entre os offsets de foco dos dois '
        'filtros, assim que a roda chega à posição (ou, em uma roda manual, quando você confirma a troca).\n\n'
        'Desligado, o focalizador fica onde está. A troca de filtro funciona mesmo sem focalizador conectado ou se '
        'o movimento falhar; o Ara registra um aviso no log.',
  ),

  // ── Foco ────────────────────────────────────────────────────────────────
  'setup.focusing.main': HelpWords(
    title: 'Focar o telescópio principal',
    body:
        'Executa o foco automático do Ara com os seus ajustes de foco e mostra a execução enquanto ela '
        'acontece.\n\n'
        '* A **busca aproximada** vem primeiro: pontos com binning por software andam em direção a estrelas menores '
        'até a varredura ficar centrada no foco (pontinhos cinza).\n'
        '* **Curva em V**: cada medição fina é um ponto (vazado = estrelas de menos para confiar); a linha é a '
        'curva que o Ara ajustou; a marca tracejada é o melhor foco calculado, e a contínua é a posição para onde '
        'ele foi.\n'
        '* **${w.focusHfrAtFocus}** vem de um quadro de confirmação feito *no* melhor foco (a imagem mostrada), '
        'então é uma medida, não a previsão da curva.\n'
        '* **Smart Focus** (depois de uma boa varredura) costuma precisar de duas ou três imagens: ele lê o quanto '
        'as estrelas estão fora de foco e vai até lá. Se a primeira imagem já parece em foco, ele ainda faz uma '
        'imagem de cada lado para conferir; as duas precisam ser piores, uma delas com clareza, ou ele faz a '
        'varredura completa em vez de confiar no número. O V dessas três imagens mostra então onde o fundo '
        'realmente está: se estiver fora do centro, uma quarta imagem vai até lá conferir, e uma quinta confirma a '
        'posição final.\n'
        '* **${w.planCancel}** interrompe a execução e devolve o focalizador ao ponto de partida, se o perfil '
        'mandar. Também cancela uma execução iniciada por uma sequência.\n\n'
        'O refoco feito por uma sequência deixa o mesmo registro aqui, então de manhã você pode conferir o da noite '
        'passada.',
  ),
  'setup.focusing.bahtinov': HelpWords(
    title: 'Focar com uma máscara de Bahtinov',
    body:
        'Para um focalizador que você gira à mão, ou quando você prefere ver o foco a procurá-lo com uma varredura. '
        'Uma máscara de Bahtinov na frente do telescópio transforma uma estrela brilhante em três espículas: duas '
        'se cruzam em X e a terceira passa entre elas. Ela só passa pelo centro do X no melhor foco.\n\n'
        '* **${w.gsStart}** faz um quadro atrás do outro com a câmera principal. O Ara encontra a estrela mais '
        'brilhante, ajusta uma linha a cada espícula e as desenha sobre a estrela: o X tracejado, a espícula do '
        'meio contínua.\n'
        '* **Escolha uma estrela e amplie.** Toque em uma estrela na imagem para medir essa em vez da mais '
        'brilhante, e o Ara fica nela. **1× / 2× / 4×** amplia a estrela; **${w.bahtinovWholeFrame}** volta para a '
        'estrela mais brilhante.\n'
        '* **O número grande** é a distância da espícula do meio ao centro do X, em pixels: a mediana dos últimos '
        'cinco quadros medidos dessa estrela, para o seeing não o fazer pular. O valor de cada quadro aparece na '
        'imagem e no gráfico. Ele é zero no foco e troca de sinal quando você passa por ele, então dá para ver de '
        'que lado você está. Com a óptica definida, ele mostra também quantos micrômetros de curso do focalizador '
        'isso representa, mais ou menos.\n'
        '* **O conselho segue o seu último movimento.** O Ara não sabe para que lado o seu botão move o focalizador, '
        'então ele diz *${w.bahtinovKeepGoing}*, *${w.bahtinovGoBack}* ou *Você passou do foco*. O número muda '
        'junto com o focalizador, então o conselho diz também o tamanho do próximo movimento comparado com o '
        'último.\n'
        '* **${w.bahtinovInFocus}** quer dizer que o desvio está dentro da zona de foco crítico. A zona vem da sua '
        'razão focal e do tamanho do pixel, que ficam nos ajustes do app, em Imaging → Optics (óptica). Sem eles, '
        'em foco quer dizer a até meio pixel.\n'
        '* **${w.bahtinovFinish}** pede para você tirar a máscara e marca o telescópio como focado quando o número '
        'grande (a mediana dos últimos quadros medidos) estava na zona: um quadro de sorte, ou estragado pelo '
        'seeing, não decide. O foco automático e as sequências não começam enquanto a leitura está em andamento, '
        'então a máscara nunca vai parar nas suas fotos.\n'
        '* **${w.bahtinovExposure}**: bem menos de um segundo para uma estrela brilhante; aumente se as espículas '
        'estiverem fracas.',
  ),
  'setup.focusing.guide': HelpWords(
    title: 'Focar a câmera de guiagem',
    body:
        'Uma leitura ao vivo para o focalizador helicoidal, girado à mão, de uma luneta guia ou de um guia fora do '
        'eixo: não há motor para fazer a varredura, então isto não é um foco automático.\n\n'
        '* **${w.guideFocusStart}** pede um quadro atrás do outro ao *guia* e mede cada um aqui: HFR (a mediana das '
        'estrelas mais brilhantes, para ficar estável enquanto você não mexe), número de estrelas, pico e FWHM. '
        'Gire o focalizador devagar até o HFR parar de cair; a linha tracejada do gráfico é o melhor HFR até '
        'agora.\n'
        '* **${w.bahtinovInFocus} ≤ N px** é quanto uma estrela deve medir nesta câmera de guiagem, calculado com '
        'a distância focal da guiagem, o tamanho do pixel e (em um OAG) a abertura do telescópio principal, com um '
        'seeing típico. Nesse valor ou abaixo dele, o cartão diz *${w.bahtinovInFocus}*: as estrelas estão tão '
        'pequenas quanto a câmera consegue mostrar, e buscar um número menor é só perseguir ruído.\n'
        '* A leitura **para sozinha** quando a mediana dos últimos 10 quadros fica abaixo dessa linha (uma mediana, '
        'para os picos do seeing não a reiniciarem). Toque em *${w.guideFocusStart}* de novo para recomeçar: a '
        'contagem de quadros, o gráfico e a imagem começam do zero, então os quadros de antes de um refoco nunca '
        'ficam no gráfico.\n'
        '* Os quadros vêm **pelo guia** (o mesmo caminho do alinhamento polar), então ele precisa estar conectado e '
        'parado: sem loop, guiagem, calibração ou pausa (pare-o antes na janela da câmera de guiagem). O Ara nunca '
        'abre a câmera de guiagem por conta própria: dois programas no mesmo sensor é o que faz a guiagem '
        'quebrar.\n'
        '* **Guia fora do eixo**: o OAG vê o mesmo plano focal da câmera principal, então o HFR dele só vale depois '
        'que o telescópio principal está em foco. O cartão espera por isso, ou marque '
        '*${w.focusAlreadyInFocus}*.\n'
        '* **${w.bahtinovExposure}**: 1–3 s serve para a maioria das câmeras de guiagem; aumente quando aparecem '
        'poucas estrelas.',
  ),
  'focus.collimation': const HelpWords(
    title: 'Estado da colimação',
    body:
        'Um brinde do foco automático em um telescópio com obstrução central (SCT, Maksutov, RC, newtoniano): uma '
        'estrela fora de foco vira um donut, e um espelho inclinado desloca a sombra da obstrução do centro do '
        'anel. Depois de cada varredura, o Ara faz a média vetorial desse desvio nas estrelas em donut perto do '
        'centro e o mostra em porcentagem do diâmetro do donut: abaixo de 5 % está bom, de 5 a 15 % é leve, acima '
        'de 15 % é significativo e vale colimar antes de continuar. Os desvios aleatórios do seeing se anulam na '
        'média; uma inclinação de verdade se soma.\n\n'
        'O desenho e a posição no relógio valem para a IMAGEM como ela aparece: os espelhamentos do seu trem óptico '
        'e o ângulo da câmera decidem o que isso é na ocular. Use-os para saber o tamanho do erro e se ele se '
        'repete, e siga o procedimento de colimação do seu telescópio para o ajuste. Uma sombra fora do centro troca de '
        'lado quando o focalizador passa pelo foco; por isso o cartão diz em que posição do focalizador foi tirada a '
        'imagem medida.\n\n'
        'Um espelho inclinado também deixa um lado dos anéis mais claro. Em donuts pequenos, o Ara calcula o desvio a '
        'partir disso. Quando o Ara vê um espelho inclinado, o cartão diz "pelo menos", porque o '
        'desvio real pode ser maior.\n\n'
        'Sem avaliação não quer dizer que está bom: o Ara não diz nada quando há menos de cinco donuts nítidos perto '
        'do centro ou quando eles não concordam entre si. Um telescópio muito descolimado pode não deixar nenhum '
        'donut nítido. Refratores e campos em foco não formam donut e não recebem avaliação.',
  ),
  'img.autofocus.method': const HelpWords(
    title: 'Método do foco automático',
    body:
        'O Ara ainda não faz nada com esta escolha. Ele mede o tamanho das estrelas (HFR) em várias posições do '
        'focalizador, ajusta uma parábola e, quando ela não serve bem, uma hipérbole. Ele usa a melhor curva e vai '
        'até o ponto mais baixo dela.',
  ),
  'img.autofocus.telescope_type': const HelpWords(
    title: 'Tipo de telescópio',
    body:
        'Estrelas fora de foco mudam de aparência conforme o tipo de óptica, e o Smart Focus aproveita isso:\n'
        '* **Refractor** (refrator) — sem obstrução central; fora de foco, a estrela se alarga (FWHM, brilho do '
        'pico).\n'
        '* **SCT / Maksutov / RC** — fora de foco, aparecem donuts: um anel brilhante em volta da sombra do espelho '
        'secundário. O diâmetro do donut cresce em proporção à distância do foco, então ele é uma régua muito '
        'direta.\n'
        '* **Newtonian** (newtoniano) — donuts também, com as espículas da aranha.\n'
        '* **Other / unknown** (outro / desconhecido) — não supõe nada: o HFR de sempre, sem os recursos de cada '
        'tipo.\n\n'
        'Com o tipo definido, o foco automático também pode aprender de que *lado* do foco você está com um só '
        'quadro (a assinatura de aberração do seu setup, aprendida na calibração), o que muitas vezes poupa uma '
        'exposição por execução. Uma escolha errada ou ausente nunca estraga o foco; só deixa esses recursos de '
        'fora.',
  ),
  'img.autofocus.filter': const HelpWords(
    title: 'Filtro do foco automático',
    body:
        'O filtro de referência quando o Ara mede os offsets de foco dos seus filtros: os outros são medidos em '
        'relação a ele. Um filtro claro de banda larga (em geral o L) é uma boa escolha. Quando está vazio, o Ara usa '
        'o filtro chamado L ou Lum. O foco automático não troca para ele: ele foca com o filtro que está colocado.',
  ),
  'img.autofocus.exposure': const HelpWords(
    title: 'Exposição do foco automático',
    body:
        'A exposição de cada quadro de teste do foco automático. Ela precisa de estrelas suficientes para uma medida '
        'confiável do HFR, mas não mais que isso: a execução inteira leva o número de passos × este tempo. 2–5 s '
        'serve para a maioria dos setups em banda larga; filtros de banda estreita podem precisar de 5–15 s para '
        'mostrar estrelas suficientes.',
  ),
  'img.autofocus.binning': const HelpWords(
    title: 'Binning do foco automático',
    body:
        'O binning dos quadros do foco automático. Binning 2 junta cada bloco de 2×2 pixels: a sensibilidade fica '
        'quatro vezes maior e o download leva um quarto do tempo. O foco não precisa da resolução total, precisa do '
        'brilho das estrelas, então 2 é um bom padrão.',
  ),
  'img.autofocus.steps': const HelpWords(
    title: 'Número de passos do foco automático',
    body:
        'Quantas posições do focalizador medir em volta da posição atual. O ajuste da curva em V precisa de pelo '
        'menos 3 pontos para valer; 7-9 é o ideal para a maioria dos setups (bom ajuste e um tempo razoável, '
        '~5-10 min no total).\n\n'
        'Mais passos seguem melhor uma curva achatada de HFR por posição, mas multiplicam o tempo da execução. Use '
        '11-15 só se a sua zona de foco crítico for muito pequena (distância focal longa e razão focal rápida) ou '
        'se estiver afinando a rotina.',
  ),
  'img.autofocus.step_size_auto': HelpWords(
    title: 'Tamanho de passo automático',
    body:
        'Ligado (o padrão), o próprio Ara dimensiona cada varredura. A primeira é larga de propósito: usa o tamanho '
        'de passo em ${w.settingsAdvancedToggle} e mede a que distância do foco o tamanho das estrelas dobra. As '
        'seguintes colocam os pontos externos a 1,5× dessa distância, então cada ponto fica na encosta do V, e não '
        'nas pontas achatadas, e dá para confiar no ajuste da curva.\n\n'
        'Se o seu focalizador informa o tamanho do passo em µm (muitos não informam: o ZWO EAF responde 0), a '
        'primeira varredura parte da zona de foco crítico da sua óptica.\n\n'
        'Desligue para usar sempre o tamanho de passo digitado em ${w.settingsAdvancedToggle}. Em '
        '${w.stepDetails}, na etapa Smart Focus, aparece o tamanho de passo que uma execução usou e por quê.',
  ),
  'img.autofocus.step_size': const HelpWords(
    title: 'Tamanho do passo do foco automático',
    body:
        'A distância entre as posições medidas, em passos do focalizador. Com **Automatic step size** (tamanho de '
        'passo automático) ligado, este é o passo da primeira varredura, larga de propósito — a não ser que o '
        'focalizador informe o tamanho do passo em µm: aí a primeira varredura parte da zona de foco crítico — e as '
        'seguintes são dimensionadas pela curva em V medida. Desligado, toda varredura usa este valor.\n\n'
        'O total deve cobrir **3-5x a zona de foco crítico (CFZ)**: se for pouco, a curva em V não tem altura '
        'suficiente para o ajuste; se for demais, você mede fora da região em que a curva é parabólica.\n\n'
        'CFZ ≈ 2 × λ × N², onde λ é o comprimento de onda (~0,55 µm para o verde) e N é a razão focal. f/4 → CFZ '
        '~17 µm; f/8 → CFZ ~70 µm. Converta os µm em passos com os passos por µm do seu focalizador.\n\n'
        'Na dúvida, deixe **Automatic step size** ligado: o Ara mede a largura do V em cada varredura e dimensiona '
        'a seguinte por ela. Desligado, comece com o padrão (50), faça um foco e olhe a curva em V. Curva achatada '
        '→ aumente o passo; V estreito e agudo → diminua.',
  ),
  'img.autofocus.trigger_temp_delta_c': const HelpWords(
    title: 'Refocar pela temperatura',
    body:
        'A maioria dos tubos se dilata e se contrai com a temperatura: uma queda de 5 °C durante a noite pode mudar '
        'o melhor foco em 50-100 passos do focalizador. Este ajuste faz um foco automático quando a temperatura '
        'informada pelo focalizador muda este tanto de °C desde a última execução.\n\n'
        '2,0 °C é um bom padrão para a maioria dos tubos de alumínio ou fibra de carbono; use menos (1,0-1,5 °C) em '
        'setups muito sensíveis à temperatura (newtonianos rápidos, refratores de grande abertura). 0 desliga o '
        'disparo pela temperatura.',
  ),
  'img.autofocus.trigger_hfr_drift_pct': const HelpWords(
    title: 'Refocar pela variação do HFR',
    body:
        'Faz um foco automático quando o HFR mediano dos últimos lights piora esta porcentagem em relação ao valor '
        'logo depois do último foco. Ele pega a perda de foco entre as execuções programadas: a causa costuma ser a '
        'temperatura, mas um seeing pior ou um movimento mecânico também aumentam o HFR.\n\n'
        '15% é um padrão equilibrado: percebe uma perda real e ignora um quadro ruim isolado. Use menos (5-10%) em '
        'banda estreita ou com exposições longas, em que um quadro ruim custa caro.',
  ),
  'img.autofocus.every_n_hours': const HelpWords(
    title: 'Refocar de tempos em tempos',
    body:
        'Faz um foco automático a cada N horas, seja qual for a temperatura ou o HFR. Pega uma mudança lenta que '
        'não aciona nenhum dos outros disparos (por exemplo, o equipamento se acomodando na primeira noite de '
        'uso).\n\n'
        '2 horas é um intervalo seguro para a maioria das sessões. Use 0 para desligar o disparo por tempo e contar '
        'só com a temperatura e o HFR.',
  ),
  'eq.focuser.move': const HelpWords(
    title: 'Mover o focalizador',
    body:
        'Leva o focalizador à posição digitada (focalizadores absolutos, em passos do motor) ou o move por um '
        'número de passos com sinal (focalizadores relativos, negativo = para dentro). Mover muda o foco: no meio '
        'de uma sequência, isso estraga o quadro atual, então este controle é para montagem e testes; durante a '
        'sessão, quem comanda o focalizador é o foco automático. Se você não sabe a posição aproximada do foco, '
        'mova em passos grandes até os donuts das estrelas ficarem menores e deixe o foco automático terminar.',
    driverNotes: {
      'ZWO':
          'O ZWO EAF é um focalizador absoluto (posições 0–60000 por padrão). Se as posições parecerem '
          'espelhadas, inverta a direção no driver, em vez de decorar valores "ao contrário".',
      'ToupTek':
          'O ToupTek AAF é absoluto, com passo máximo configurável; confira o ajuste de folga dele: algumas '
          'dezenas de passos de compensação melhoram visivelmente a curva em V do foco automático.',
      'Gemini':
          'O Gemini Automatic Astro Focuser Pro é absoluto; como a resolução dos passos é alta, o tamanho do '
          'passo do foco automático precisa ser maior do que se imagina.',
      'Astroasis':
          'O Oasis Focuser informa a temperatura da sua sonda, o que permite refocar pela temperatura sem um '
          'sensor separado.',
    },
  ),

  // ── Alinhamento polar ───────────────────────────────────────────────────
  'setup.polar_align.flow': HelpWords(
    title: 'Alinhamento polar: ${w.polarHome}, iniciar, ajustar, concluir',
    body:
        '* **${w.polarHome}** — toda execução começa na posição Home da montagem (tubo apontado para o polo, '
        'contrapesos para baixo). Se a montagem encontra a posição sozinha, toque em ${w.polarHome} e espere ela '
        'chegar; em qualquer outra, coloque-a você mesmo na posição inicial. Uma montagem estacionada é '
        'desestacionada antes.\n'
        '* **${w.polarStart}** — a câmera faz um plate solve em cada uma de três paradas enquanto o motor de AR dá '
        'dois giros, cada um com metade do ajuste *${_name(w.paKnobSpread)}* (60° no total por padrão), para o lado '
        'que o ajuste *${w.polarKnobEastDirection}* diz (leste no norte, oeste no sul, se você não mudar). O '
        'círculo que passa pelos três pontos mostra para onde o eixo da montagem realmente aponta (uma câmera torta '
        'em relação ao eixo não acrescenta erro). Na primeira vez em uma montagem, fique com a mão na chave de '
        'energia dela.\n'
        '* **${w.polarStepAdjust}** — cada plate solve mostra ao vivo o que você faz nos parafusos. '
        '${w.polarHintLower}/${w.polarHintRaise} e ${w.polarHintMoveEast}/${w.polarHintMoveWest} dizem qual '
        'parafuso girar. Toque em ${w.polarDone} quando estiver satisfeito: nada impede.\n'
        '* **${w.polarMeasureAgain}** — aparece quando as fotos mostram que algo além dos parafusos se moveu: a '
        'montagem escorregou, o tripé cedeu ou a câmera girou no suporte. Os números ficam cinza, porque já não '
        'valem. Nada se move até você tocar: tire antes as mãos da montagem. Ela volta ao ponto em que a execução '
        'começou e mede de novo. Um deslocamento pequeno demais para importar não é mostrado.\n'
        '* **${w.polarDone}** — a montagem vai para Home, uma medição nova sobre o mesmo giro dá o resultado, sem '
        'aproveitar nada da leitura ao vivo, e a montagem volta para Home. Quando há tempo e espaço, ela mede um '
        'quarto ponto, para revelar uma montagem que não gira direito: o ± cresce, e o resultado avisa. O resultado '
        'diz quão bom o alinhamento realmente está. ${w.polarAdjustAgain} começa uma nova execução a partir de '
        'Home.\n'
        '* **${_name(w.polarKnobFramesPerPoint)}** — cada ponto é a média de vários quadros (3 por padrão). Um '
        'ponto que continua espalhado mais de 3″ depois de refeito uma vez marca o resultado como *ruidoso*.\n'
        '* Todo giro de medição usa só o motor de AR, nunca um GoTo nem um movimento em Dec, como o alinhamento '
        'polar de três pontos do NINA. Os limites da própria montagem continuam valendo.\n'
        '* **${w.polarStop}** para a montagem onde ela estiver, em qualquer etapa e enquanto ela vai para Home.\n'
        '* **${w.polarAzimuth}** é um arco real no céu (com cos alt). O NINA mostra o ângulo em si, cerca de '
        '1/cos(latitude) maior (1,5× a 48°); o visual Padrão mostra o valor do NINA ao lado do valor do Ara.\n'
        '* Uma medição que começa a mais de 2° do polo avisa que a correção é menos confiável: chegue mais perto e '
        'execute de novo. Acima de 10°, confira as coordenadas do local e se a montagem girou só em AR.',
  ),
  'img.polar.target_tolerance_arcmin': HelpWords(
    title: 'Tolerância do alinhamento polar',
    body:
        'A que distância do polo o alinhamento conta como pronto. Os motores de um alinhador polar param quando o '
        'erro entra nessa faixa, e a leitura avisa quando uma medida dentro dela é incerta demais para confirmar. '
        '${w.polarDone} não espera por isso: a decisão é sua.',
  ),
  'img.polar.polar_aligner_auto': HelpWords(
    title: w.polarKnobAlignerAuto,
    body:
        'Só importa em um setup com alinhador polar. Ligado, o alinhamento polar gira os motores dele depois de '
        'cada medição. Desligado, ele mostra os giros e você os faz à mão.',
  ),
  'img.polar.turn_spread_deg': HelpWords(
    title: _name(w.paKnobSpread),
    body:
        'Quanto a montagem gira em AR, no total, enquanto mede o eixo: de 20° a 90°, 60° por padrão. Ela dá dois '
        'giros de metade disso. A verificação depois de ${w.polarDone} dá três giros de um terço quando mede um '
        'quarto ponto. Nenhuma das duas passa desse valor. Uma abertura maior mede o eixo com mais precisão: três '
        'quadros próximos deixam o eixo mal definido. Se a abertura inteira puder erguer o contrapeso acima do '
        'nível, o Ara gira menos e avisa. A montagem gira com o motor de AR, nunca com um GoTo.',
  ),
  'img.polar.coarse_exposure_seconds': HelpWords(
    title: _name(w.polarKnobMainExposure),
    body:
        'A exposição da câmera principal, de 0,1 a 60 segundos, em todas as medições quando a câmera do alinhamento '
        'polar é a principal. O campo do polo tem poucas estrelas, então use uma exposição mais longa com uma '
        'câmera pouco sensível.',
  ),
  'img.polar.camera': HelpWords(
    title: 'Câmera do alinhamento polar',
    body:
        'Qual câmera mede o eixo de AR, mostra ao vivo os seus giros nos parafusos e faz os plate solves depois de '
        '${w.polarDone}.\n\n'
        '* **${w.polarKnobCameraGuide}** (o padrão): cerca de um quadro por segundo pelo guia, resolvido com a '
        'óptica da guiagem.\n'
        '* **${w.polarKnobCameraMain}**: com o plate solver e a óptica dela, na exposição da câmera principal. É '
        'mais lenta, mas vê mais estrelas; use-a quando a câmera de guiagem não consegue resolver o campo do polo. '
        'O início é recusado enquanto a câmera principal não estiver conectada.',
  ),
  'img.polar.frames_per_point': HelpWords(
    title: _name(w.polarKnobFramesPerPoint),
    body:
        'Uma medição resolve três pontos em dois giros de AR; a verificação depois de ${w.polarDone} mede um quarto '
        'ponto quando há tempo e espaço. Em cada ponto, o alinhamento polar faz este número de quadros com a '
        'montagem parada (1 a 5, 3 por padrão) e calcula a média, para um plate solve ruidoso não mover o eixo. O '
        'espalhamento dos plate solves fica no log.\n\n'
        'Um ponto que se espalha mais de 3″ é refeito uma vez. Se continuar espalhado, a execução segue, mas a '
        'leitura ou o resultado diz que a medição está ruidosa: verifique o foco e o seeing, ou use mais quadros '
        'por ponto.',
  ),
  'img.polar.east_direction': HelpWords(
    title: w.polarKnobEastDirection,
    body:
        'Para que lado o eixo de AR gira em uma execução do alinhamento polar. O alinhamento polar de três pontos '
        'do NINA gira para leste por padrão.\n\n'
        '* **${w.polarKnobEastDirectionAuto}** (o padrão): leste no hemisfério norte, oeste no hemisfério sul.\n'
        '* **${w.polarKnobEastDirectionEast}** ou **${w.polarKnobEastDirectionWest}**: sempre para esse lado.\n\n'
        'Toda execução começa em Home, de onde dois giros para qualquer lado são seguros. Se a sua montagem girar '
        'para o lado contrário do ajuste, a medição funciona do mesmo jeito: os quadros resolvidos dizem para onde '
        'ela foi.',
  ),

  // ── Guiagem ─────────────────────────────────────────────────────────────
  'eq.mount.goto': HelpWords(
    title: 'Coordenadas do GoTo',
    body:
        'Move a montagem até a ascensão reta (em horas, 0–24) e a declinação (em graus, −90 a +90) digitadas. As duas '
        'são JNow: as coordenadas do céu de hoje. Um catálogo em geral dá J2000, e esses números caem cerca de um terço '
        'de grau fora do alvo aqui; digite-os em ${w.appShellTabPlanning}. O Ara converte o alvo para as coordenadas '
        'que a sua montagem usa, então a posição mostrada acima pode ser um pouco diferente do que você digitou.\n\n'
        'É um movimento direto por coordenadas, sem plate solve para conferir depois: a precisão é só a do seu '
        'alinhamento. Para enquadrar um alvo que vai fotografar, prefira ${w.appShellTabPlanning}, que move a montagem '
        'E centraliza com plate solve. Nunca use o GoTo às cegas com obstáculos perto do telescópio.',
    driverNotes: {
      'ZWO':
          'As montagens harmônicas da série AM se movem rápido e com força: antes de um GoTo grande, confira com '
          'cuidado se o conjunto de imagem passa livre pelo tripé ou pilar, porque não há contrapeso para lembrar '
          'você do espaço que ela ocupa ao girar.',
      'Sky-Watcher':
          'Pelo SynScan, a precisão do GoTo depende do alinhamento feito no controle de mão ou no aplicativo; é muito '
          'recomendável centralizar com plate solve depois do movimento.',
    },
  ),
  'eq.guider.host': const HelpWords(
    title: 'Host do guia',
    body:
        'Onde o programa de guiagem (o PHD2 ou o OpenAstro Guider, que vem com o Ara) está em execução. "localhost" '
        'quer dizer que ele roda no próprio computador do setup, que é o normal. Só mude se você rodar o guia de '
        'propósito em outra máquina da rede.',
  ),
  'eq.guider.port': const HelpWords(
    title: 'Porta do guia',
    body:
        'A porta TCP da interface de controle do guia. O PHD2 e o OpenAstro Guider usam a 4400 por padrão. Só mude '
        'se você mudou a porta no próprio guia.',
  ),
  'eq.guider.profile': const HelpWords(
    title: 'Perfil do guia',
    body:
        'Qual perfil de equipamento o guia deve carregar quando o Ara se conecta a ele. "Automatic" (automático) usa '
        'o perfil do guia que o Ara nomeia com o perfil ativo do Ara; escolha um dos perfis do próprio guia '
        '(listados enquanto ele está conectado) para fixá-lo. Os perfis do guia guardam a câmera, a montagem e a '
        'calibração, então apontar para o errado conecta o equipamento errado.',
  ),
  'eq.guider.setup_type': HelpWords(
    title: w.wizardGuidingSetup,
    body:
        'Como a sua câmera de guiagem vê o céu: por uma luneta guia separada, montada no telescópio principal, ou '
        'por um guia fora do eixo (OAG), que desvia um canto do caminho óptico do telescópio principal. Isso define '
        'qual distância focal vale para os pixels da guiagem: a luneta guia usa a distância focal dela, curta; o '
        'OAG usa a do telescópio principal. Se estiver errado, nenhum número de erro da guiagem faz sentido. '
        'Também decide se o guia recebe o rotador da câmera principal: só a câmera de guiagem de um OAG gira com '
        'ele.',
  ),
  'eq.guider.guide_focal_length': const HelpWords(
    title: 'Distância focal da guiagem',
    body:
        'A distância focal da luneta guia (mm). Com o tamanho do pixel da câmera de guiagem, ela define a escala em '
        'arcsec/pixel do guia, que o OpenAstro Guider usa nos limites de brilho da estrela e no gráfico de '
        'guiagem.\n\n'
        'Deixe **0** para manter o que o perfil do OpenAstro Guider já tem. Digite um valor para enviá-lo ao '
        'conectar.',
  ),
  'eq.guider.guide_pixel_size': const HelpWords(
    title: 'Tamanho do pixel da guiagem',
    body:
        'O tamanho do pixel da câmera de guiagem (µm). Com a distância focal da guiagem, dá a escala em arcsec/pixel '
        'do guia.\n\n'
        'Deixe **0** para manter o valor do perfil do OpenAstro Guider.',
  ),
  'eq.guider.guide_camera': HelpWords(
    title: w.focusGuideCamera,
    body:
        'Qual câmera o guia usa para acompanhar uma estrela: escolha aqui a sua câmera pequena de guiagem, nunca a '
        'câmera principal. A lista traz os drivers que o próprio guia detectou e todas as câmeras encontradas em um '
        'servidor Alpaca: o de "Alpaca host" e "Alpaca port" abaixo e os que "Discover Alpaca" encontrar, lidos '
        'pelo setup. Uma entrada Alpaca aparece como "Nome (host:porta/N)"; ao escolhê-la, o host e a porta Alpaca '
        'também são preenchidos, para o guia apontar para esse servidor quando você tocar em "Apply to guider" '
        '(aplicar ao guia). Um "Alpaca Camera" simples, sem host e porta, não pode ser aplicado.',
  ),
  'eq.guider.guide_camera_id': const HelpWords(
    title: 'ID da câmera de guiagem',
    body:
        'O identificador que o guia usa para distinguir câmeras do mesmo modelo (por exemplo, duas câmeras ZWO em um '
        'setup). Em geral é preenchido sozinho quando você escolhe a câmera; só edite à mão se o guia insistir em '
        'usar a errada de duas câmeras iguais.',
  ),
  'eq.guider.guide_mount': const HelpWords(
    title: 'Montagem da guiagem',
    body:
        'A conexão que o guia usa para enviar os pulsos de correção à montagem. "On-camera" quer dizer que os pulsos '
        'vão pelo cabo ST-4, da câmera de guiagem à montagem; uma entrada de montagem ASCOM, INDI ou Alpaca quer '
        'dizer que os pulsos vão pela conexão do driver da montagem (em geral mais confiável, e o guia fica sabendo '
        'para onde ela aponta). As montagens Alpaca vêm só do servidor da câmera de guiagem (ou de "Alpaca host" e '
        '"Alpaca port" abaixo), porque o guia fala com um só servidor Alpaca por perfil.',
  ),
  'eq.guider.aux_mount': const HelpWords(
    title: 'Montagem auxiliar',
    body:
        'Uma segunda conexão opcional com a montagem, usada só para LER para onde o telescópio aponta, enquanto os '
        'pulsos da guiagem continuam pela conexão acima. É útil com a guiagem por ST-4, em que o cabo dos pulsos '
        'não leva a posição: com a conexão auxiliar, o guia inverte sozinho a calibração depois de uma virada de '
        'meridiano.',
  ),
  'eq.guider.rotator': HelpWords(
    title: w.wizardReviewSecRotator,
    body:
        'Só para um guia fora do eixo. O guia supõe que o rotador que você informa gira a câmera DE GUIAGEM, e gira '
        'a calibração a cada movimento dele para a guiagem manter a direção certa. Com um OAG isso é verdade, então '
        'escolha aqui o rotador da câmera principal. Com uma luneta guia separada é falso: a câmera de guiagem '
        'nunca gira, e dar ao guia esse rotador faz ele girar uma calibração boa — cada dithering vira uma espiral, '
        'e as estrelas saem riscadas. Por isso o Ara só oferece isto em um OAG e, nos outros casos, informa "None" '
        '(nenhum) ao guia.',
  ),
  'eq.guider.alpaca_host': const HelpWords(
    title: 'Host Alpaca',
    body:
        'O endereço da ponte Alpaca que o guia usa para falar com câmeras e montagens pela rede. Em um setup padrão, '
        'é o próprio computador do setup (127.0.0.1). É preenchido para você quando escolhe na lista uma câmera de '
        'guiagem Alpaca; digite só quando os seus dispositivos estão em um servidor Alpaca que a lista não mostra.',
  ),
  'eq.guider.alpaca_port': const HelpWords(
    title: 'Porta Alpaca',
    body:
        'A porta da ponte Alpaca (por padrão, 6800 em um setup OpenAstro e 11111 em um servidor ASCOM Remote comum). '
        'Precisa ser a porta que a ponte realmente usa: veja a página web de configuração dela.',
  ),
  'eq.guider.ra_aggressiveness': HelpWords(
    title: w.guideRaAggressiveness,
    body:
        'A fração (0–1) de cada erro medido em AR que o OpenAstro Guider corrige por ciclo. Valores menores guiam '
        'com mais suavidade (menos oscilação e menos perseguição do seeing); valores maiores seguem mais rápido uma '
        'deriva real.\n\n'
        '**0,7** é um bom padrão. Baixe para perto de 0,5 se a guiagem oscilar; suba para perto de 0,9 só em uma '
        'montagem firme e bem comportada.',
  ),
  'eq.guider.dec_aggressiveness': HelpWords(
    title: w.guideDecAggressiveness,
    body:
        'A fração (0–1) de cada erro medido em Dec que o OpenAstro Guider corrige por ciclo. A ideia é a mesma da '
        'agressividade em AR; em Dec é comum usar um pouco menos, por causa da folga quando o sentido se inverte.',
  ),
  'eq.guider.minimum_move': HelpWords(
    title: w.guideSuggestMinMoveRa,
    body:
        'O menor erro em AR (em pixels da guiagem) a que o OpenAstro Guider reage. Erros menores são ignorados, para '
        'a montagem não perseguir o ruído do seeing.\n\n'
        '**~0,15 px** é o típico. Aumente com seeing ruim para acalmar as correções; diminua só com uma montagem e '
        'um céu muito estáveis.',
  ),
  'eq.guider.dec_minimum_move': HelpWords(
    title: w.guideSuggestMinMoveDec,
    body:
        'O menor erro em Dec (em pixels da guiagem) a que o OpenAstro Guider reage. A Dec deriva devagar, e a '
        'maioria das montagens tem folga em Dec, então uma zona morta um pouco maior que a de AR evita que o guia '
        'inverta o sem-fim à toa.\n\n'
        '**0,15–0,3 px** é o típico. Se as correções em Dec oscilarem (passam do ponto e depois voltam), aumente '
        'este valor antes de baixar a agressividade em Dec.',
  ),
  'eq.guider.dec_guide_mode': HelpWords(
    title: w.guideDecMode,
    body:
        'Como o OpenAstro Guider corrige a declinação:\n\n'
        '* **Auto**: corrige no sentido em que o erro aparecer.\n'
        '* **North / South** (norte / sul): só empurra nesse sentido. É útil em montagens com muita folga em Dec: '
        'escolha o lado da subida, para a folga ficar sempre tomada.\n'
        '* **Off** (desligado): sem guiagem em Dec (só AR).\n\n'
        '**Depois de uma virada de meridiano** a mesma deriva pode precisar do outro sentido, e um modo North ou South '
        'deixa de corrigi-la. Se o modo veio de uma medição (**${w.gsCardTitle}** ou o Assistente de Guiagem o define quando '
        'a folga é grande demais para compensar), o Ara o volta para Auto antes da virada e avisa. Se foi você que o '
        'escolheu nas configurações, ele fica como está e o Ara dá um alerta. Com outra montagem, ele sempre volta para Auto.\n\n'
        'O Ara envia o modo ao OpenAstro Guider, inclusive Auto.',
  ),
  'eq.guider.dither_every_n': const HelpWords(
    title: 'Dithering a cada N quadros',
    body:
        'Depois de cada N lights capturados, o guia desloca o telescópio alguns pixels em uma direção aleatória '
        'antes da próxima exposição. Quando você empilha os quadros, os pixels quentes e o ruído de padrão fixo caem '
        'em lugares diferentes de cada exposição e somem na média: o dithering é a melhoria mais barata que existe '
        'para o empilhamento. 1 faz dithering depois de cada quadro (melhor qualidade, mais lento); 3–5 é um bom '
        'equilíbrio; 0 desliga.',
  ),
  'eq.guider.dither_main_px': const HelpWords(
    title: 'Amplitude do dithering',
    body:
        'Quanto deslocar a imagem entre as exposições, em **pixels da câmera principal** (o que se move nas suas '
        'fotos). Na hora do dithering, o Ara converte em pixels da câmera de guiagem com as duas escalas de imagem, '
        'como faz o PHD2. Amplitudes maiores espalham melhor o ruído de padrão fixo, mas demoram mais a '
        'estabilizar.\n\n'
        '* **3-5 px**: conservador. Estabiliza rápido na maioria das montagens. 5 é o padrão.\n'
        '* **5-10 px**: agressivo. Reduz mais o ruído no empilhamento; precisa de uma montagem estável e um bom '
        'RMS.\n'
        '* **>10 px**: em geral, um exagero.',
  ),
  'eq.guider.settle_arcsec': const HelpWords(
    title: 'Tolerância de estabilização',
    body:
        'Depois de um dithering, a guiagem está estável quando o erro fica dentro deste número de **segundos de '
        'arco** durante o tempo de estabilização. Segundos de arco querem dizer o mesmo em qualquer luneta guia; na '
        'hora do dithering, o Ara os converte em pixels da câmera de guiagem.\n\n'
        '1,5″ é o padrão. Em uma noite de seeing ruim, o dithering usa o dobro do RMS recente da guiagem quando esse '
        'valor é maior (até 4″), para ainda conseguir estabilizar.',
  ),
  'eq.guider.settle_time': HelpWords(
    title: w.wizardReviewRowSettle,
    body:
        'Depois de um dithering ou de um novo início da guiagem, o erro precisa ficar abaixo da tolerância durante '
        'este número de segundos antes da próxima exposição. Assim um quadro não começa enquanto a montagem ainda '
        'está se recuperando do movimento. Tempo de menos arrisca estrelas riscadas no começo do quadro; tempo '
        'demais desperdiça a noite.',
  ),
  'eq.guider.settle_timeout_sec': const HelpWords(
    title: 'Tempo limite da estabilização',
    body:
        'Quanto esperar pela estabilização. Se o guia não estabilizou até lá, o Ara espera mais uma vez enquanto '
        'guia; se continuar instável, a próxima exposição começa e o quadro fica marcado como iniciado antes de a '
        'guiagem se estabilizar.\n\n'
        '60 s é o padrão. Suba para 120-180 s em montagens lentas; baixe para 30 s se você prefere perder quadros a '
        'gastar tempo com um guia travado.',
  ),
  'eq.guider.recal_on_flip': const HelpWords(
    title: 'Recalibrar na virada de meridiano',
    body:
        'Depois de uma virada de meridiano, o telescópio está do outro lado da montagem, então o "para que lado é '
        'oeste" da câmera de guiagem fica espelhado. A maioria dos setups modernos só inverte os dados da '
        'calibração, mas algumas combinações de montagem e guia guiam mal depois da virada se o guia não refizer uma '
        'calibração completa. Use isto se os primeiros quadros depois da virada mostrarem a guiagem fugindo em Dec.',
  ),

  // ── Planejamento ────────────────────────────────────────────────────────
  'safety.policies.on_guider_lost': const HelpWords(
    title: 'Quando o guia se perde',
    body:
        'O que fazer quando o guia perde a estrela. A causa costuma ser uma nuvem, uma estrela que saiu da câmera de '
        'guiagem ou uma calibração ruim.\n\n'
        '* **Pause + retry**: pausa o plano. Depois de uma estrela perdida, o plano continua quando o guia tem a '
        'estrela de novo. Depois de uma conexão perdida, o Ara tenta se conectar de novo até acabar o tempo de '
        '**Retry timeout (s)**. Bom para noites claras com uma nuvem de vez em quando.\n'
        '* **Skip target**: pula este alvo na hora e segue em frente.\n'
        '* **Abort sequence**: para a sessão inteira.',
  ),
  'safety.policies.guider_retry_timeout': const HelpWords(
    title: 'Tempo para reconectar o guia',
    body:
        'Por quanto tempo o Ara tenta se conectar de novo ao guia depois que a conexão com ele cai. Quando o tempo '
        'acaba, o Ara para de tentar e avisa você: conecte o guia você mesmo e depois retome um plano que esteja '
        'esperando.\n\n'
        '60 s é um bom padrão. Uma estrela-guia perdida não usa este tempo.',
  ),
  'diagnostics.mode': HelpWords(
    title: 'Modo de diagnóstico',
    body:
        'O que o Ara faz em uma falha crítica, por exemplo quando o disco está cheio ou o guia não volta.\n\n'
        '* **${_name(w.criticalNotifyOnly)}** (padrão): o Ara diz a você o que deu errado. Ele não pausa nem para um '
        'plano por causa desta escolha.\n'
        '* O Ara ainda não faz nada com **${w.criticalPause}** e **${w.criticalAbort}**, então não dá para '
        'escolhê-las. Um perfil que tem uma delas fica com ela até você escolher '
        '${_name(w.criticalNotifyOnly)}.\n\n'
        'O que o Ara faz quando o guia se perde ou o disco está quase cheio é definido em '
        'Unattended running → When to stop.',
  ),
  'session.notifications.pushover_token': const HelpWords(
    title: 'Token de aplicativo do Pushover',
    body:
        'O Pushover é um serviço pago (US\$ 5, uma vez só) que entrega mensagens no seu celular ou computador. Ele '
        'precisa de dois valores. Para este, entre em pushover.net, crie um aplicativo lá (com qualquer nome, por '
        'exemplo Ara) e cole aqui o token de API dele. A sua chave de usuário, da primeira página depois que você '
        'entra, vai no campo abaixo.\n\n'
        'Deixe vazio para desligar o Pushover. O alerta sonoro funciona à parte.',
  ),
  'session.notifications.on_critical_diagnostic': const HelpWords(
    title: 'Falhas de dispositivos e do Ara',
    body:
        'Envia uma mensagem quando algo está errado com um dispositivo ou com o próprio Ara, mesmo que seja só um '
        'aviso. Exemplos: o guia se perde, a câmera ou a montagem perde a conexão, a câmera não esfria, a montagem '
        'para de acompanhar o céu. Uma falha crítica em um plano também é enviada.\n\n'
        'Tempo inseguro e uma montagem que chega a um de seus limites são enviados em "Safety event".',
  ),
  'session.notifications.on_safety_event': const HelpWords(
    title: 'Evento de segurança',
    body:
        'Envia uma mensagem quando o Ara age para manter o setup seguro, ou não consegue:\n\n'
        '* **Tempo inseguro**: o monitor de segurança ou um limite de tempo diz que o céu não está seguro, ou a '
        'cúpula não fecha\n'
        '* **A montagem**: ela chega ao limite de folga ou ao meridiano, ou uma virada de meridiano precisa de você\n'
        '* **Uma parada**: uma parada de emergência, um fim de noite com problemas ou que para antes da hora, ou um '
        'desligamento enquanto ninguém está presente\n\n'
        'Esta opção controla só a mensagem. O que o Ara faz é definido pelas políticas de segurança e não muda.',
  ),
  'session.notifications.on_plate_solve_failed': const HelpWords(
    title: 'Falha do plate solve (×N)',
    body:
        'O Ara ainda não faz nada com isto: esta opção não envia nenhuma mensagem. Um plate solve que falha '
        'aparece no app mesmo assim, e pode chegar ao seu celular por "Critical diagnostic", "Safety event" ou '
        '"Sequence paused".',
  ),
  'session.filenames.date_separator': const HelpWords(
    title: 'Separador de data',
    body:
        'O Ara ainda não faz nada com isto. O modelo do nome do arquivo decide onde a data fica. Uma data sempre '
        'tem a forma `2026-05-29`, e cada `/` no modelo começa uma pasta.',
  ),
  'safety.policies.park_if_no_more_targets': HelpWords(
    title: w.runStartPark,
    body:
        'O que a montagem faz quando um plano termina.\n\n'
        '* **Ligado**: a montagem estaciona depois da última etapa de um plano com alvos. O ${w.shellSimpleMode} sempre acrescenta uma etapa de estacionamento quando você inicia o plano. No visual Padrão, a caixa **${w.runStartPark}** da janela que inicia o plano já vem marcada, e você pode desmarcá-la para uma execução.\n'
        '* **Desligado**: o ${w.shellSimpleMode} não estaciona a montagem. No visual Padrão, a montagem só estaciona quando o plano já tem uma etapa de estacionamento ou quando você marca a caixa. Uma montagem que não estaciona continua rastreando depois que o plano termina: pare ou estacione você mesmo antes que ela possa alcançar o pilar.\n\n'
        'Um plano que já está rodando mantém as próprias etapas, e darks, bias ou flats sozinhos não ganham essa etapa de estacionamento.\n\n'
        'No visual Padrão, a configuração não marca a caixa quando:\n\n'
        '* o setup não tem montagem, ou a montagem não pode estacionar\n'
        '* o plano não tem uma etapa **Unpark Scope** antes do primeiro alvo (os modelos que vêm com o Ara não têm): a próxima execução começaria com a montagem estacionada\n'
        '* o plano inteiro se repete\n'
        '* o plano não tem GoTo, e a posição da montagem não está verificada',
  ),
  'session.rotate_by_hand': HelpWords(
    title: w.rotateTitle,
    body:
        'Um setup sem rotador motorizado também consegue o enquadramento que você planejou. No planejamento, '
        'enquadre o alvo no céu e escolha o ângulo, leve a montagem até lá (GoTo) e abra **${w.planRotateCamera}**, '
        'na barra de ferramentas ou no cartão "Framing" (enquadramento).\n\n'
        '* Defina uma **${w.rotateExposure}** e um **binning**. Os quadros da leitura usam binning por padrão, em '
        '${w.rotateSingle} e em ${w.rotateLoop} (o maior da câmera, até 4×4): um transferidor não precisa de '
        'resolução, e quadros com binning são baixados e resolvidos várias vezes mais rápido, com uma exposição bem '
        'mais curta. **${w.rotateSingle}** faz um quadro a cada toque em *${w.rotateTakeFrame}*: fotografe, gire, '
        'fotografe de novo. **${w.rotateLoop}** resolve um quadro atrás do outro enquanto você gira, até você '
        'parar.\n'
        '* Cada plate solve mostra a que distância o ângulo da câmera está do planejado. Solte a câmera, gire-a mais '
        'ou menos esse tanto e veja o próximo. **${w.rotateHintKeep}** quer dizer para o mesmo lado; '
        '**${w.rotateHintBack}** quer dizer que você passou do ponto.\n'
        '* Dentro da tolerância de rotação aparece **${w.rotateHintOnTarget}**. Toque em **${w.rotateDone}**: o Ara '
        'faz um quadro 1×1 com a exposição completa do plate solve e decide por ele. **${w.rotateHintApproved}** '
        'quer dizer: aperte a câmera, está pronto. **${w.rotateHintNotQuite}** diz a que distância está o plate '
        'solve em resolução total, então continue ajustando. A imagem é o quadro resolvido, com o norte marcado e o '
        'enquadramento planejado por cima, e a caixa âmbar no céu mostra para onde a câmera realmente aponta, ao '
        'lado do enquadramento planejado (azul).\n'
        '* Um giro de 180° dá o mesmo enquadramento, então a leitura sempre mostra o caminho mais curto.\n\n'
        'Um setup que não consegue fazer plate solve (sem um plate solver instalado ou sem a óptica no perfil) não '
        'pode usar a leitura; o *Center and Rotate* da execução ainda centraliza o alvo.',
  ),
  'plan.optimal_sub_calculator': HelpWords(
    title: w.subCalculatorTitle,
    body:
        'As mesmas contas do ${w.tonightSkyTitle}, da janela do plano e do conselheiro do editor de sequências, para '
        'você experimentar: mude qualquer valor e veja a exposição e as horas mudarem. O mínimo de Glover é a '
        'exposição a partir da qual o ruído de leitura da câmera soma menos que a sua tolerância ε ao ruído do '
        'empilhamento (t = C(ε) · R² / P com C = 1 / ((1 + ε)² − 1), cerca de 10 · R² / P com 5 %, sendo P o fluxo '
        'do céu por pixel, calculado com a abertura, a escala do pixel, a QE, a banda do filtro e o brilho do céu); '
        'o máximo é onde só o céu já enche o poço do pixel. Informe o brilho superficial de um alvo e aparecem os '
        'níveis de integração, com os valores usados.\n\n'
        'Ela abre com os valores do seu perfil e com o k do modelo do céu ajustado para o seu setup, no tipo do '
        'primeiro filtro; se você escolher outro tipo, entram a banda que o seu perfil tem para ele (ou a padrão) e '
        'o k dele. Nada aqui é gravado no perfil.',
  ),
  'img.defaults.sky_model_calibration': HelpWords(
    title: 'Calibração do modelo do céu',
    body:
        'As horas do planejador partem de um fluxo do céu calculado com números de ficha técnica: abertura, escala '
        'do pixel, eficiência quântica, a banda do filtro e o brilho do céu do seu local. Um setup real perde luz '
        'que a ficha não conta (transmissão, uma curva de QE que não fica no pico), então o Ara ajusta um fator k '
        'para cada tipo de filtro com a sua própria biblioteca: o fundo do céu de cada light recente (os 5 % de '
        'pixels mais escuros) contra a exposição dele. Com duas ou mais durações de exposição, o ajuste encontra o '
        'pedestal da câmera sozinho e nenhum bias é preciso; com uma só, um bias o fixa. k é o céu medido dividido '
        'pelo céu calculado; um tipo passa quando o k fica entre 0,4 e 1,5 e o espalhamento fica abaixo de 30 % em '
        'pelo menos três quadros. Um tipo que não passa mostra os números e o motivo, e não é aplicado.\n\n'
        '"Recalibrate from recent frames" refaz o ajuste com os últimos 90 dias quando você quiser. Um tipo que '
        'passa é aplicado: as horas do ${w.tonightSkyTitle} (multiplicadas por 1/k, porque uma perda escurece o alvo e '
        'o céu por igual) e a exposição da janela do plano e do conselheiro usam esse valor, e o detalhe das horas em '
        'cada linha mostra o k usado.',
  ),
  'img.defaults.noise_tolerance_pct': HelpWords(
    title: 'Tolerância de ruído da exposição ideal',
    body:
        'O critério de Glover pergunta: quanto tempo uma exposição precisa ter para o ruído do próprio céu encobrir '
        'o ruído de leitura da câmera? Este ajuste é a linha do "encoberto o bastante": a porcentagem do ruído '
        'total do empilhamento que o ruído de leitura pode somar. 5 % é o número que o Dr. Robin Glover (SharpCap) '
        'tornou popular. Baixe (2–3 %) para exposições mais longas e menos arquivos, perdendo mais a cada quadro '
        'estragado; suba (8–10 %) quando a guiagem ou o vento limitam as suas exposições e você aceita um pouco '
        'mais de ruído de leitura no empilhamento.\n\n'
        'É uma preferência de planejamento deste aparelho, não um ajuste do perfil: o ${w.tonightSkyTitle}, a janela do '
        'plano e o conselheiro do editor de sequências a usam. As horas de integração não dependem dela: vêm só do '
        'fluxo do céu e do alvo.',
  ),
  'app.newer_version': HelpWords(
    title: 'Versões mais novas do app',
    body:
        'No máximo uma vez por dia, o app pergunta a um endereço na internet se saiu uma versão mais nova do app. '
        'Se saiu, uma mensagem curta com um link para a página de download aparece enquanto nenhum plano está em '
        'execução. Feche a mensagem, e essa versão não aparece de novo. O app não baixa nem instala nada sozinho.\n\n'
        'Com uma versão beta, você fica sabendo das betas mais novas e da versão final. Com uma versão final, você '
        'nunca é avisado de uma beta.\n\n'
        'O pedido não diz nada sobre você nem sobre o seu setup. Sem internet, o app não diz nada e funciona como '
        'sempre. Este ajuste fica neste aparelho.',
  ),
  'session.notifications.alarm_delay': const HelpWords(
    title: 'Espera do alarme de segurança',
    body:
        'Quando o Ara informa condições inseguras (monitor de segurança, limite de clima ou parada de emergência), '
        'o app mostra o alarme na tela na hora, mas espera estes segundos antes de começar a tocar repetidamente. Se '
        'você está diante da tela, pode silenciar o alarme antes que ele toque. Ele toca no volume deste aparelho, '
        'que o Ara não muda: aumente-o antes de dormir e deixe o app aberto. O servidor avisa ANTES de reagir, '
        'então o alarme e o estacionamento acontecem ao mesmo tempo. Quando as condições voltam a ser seguras, o '
        'alarme do clima para sozinho; uma parada de emergência toca até você silenciar o alarme.',
  ),
  'session.notifications.alarm_tone': const HelpWords(
    title: 'Toque do alarme de segurança',
    body:
        'O toque que o alarme de segurança repete até ser silenciado: uma sirene de dois tons (padrão, a mais '
        'difícil de não ouvir dormindo), bipes triplos urgentes ou um carrilhão crescente, mais suave. Vale só para '
        'este aparelho: o computador do quarto e o do observatório podem ter cada um o seu. Ele toca no volume '
        'deste aparelho, que o Ara não muda: aumente-o antes de dormir e deixe o app aberto. Um celular ou tablet '
        'também precisa ficar com a tela ligada; um computador não pode suspender.',
  ),
  'setup.presleep': HelpWords(
    title: w.preSleepTitle,
    body:
        'Um autoteste único do setup como ele está, lido de novo do Ara a cada vez: a montagem e a câmera conectadas '
        '(outros dispositivos escolhidos e falhas desta noite sem solução são avisos), o espaço livre contra os seus '
        'limites de armazenamento, o plate solver e o banco de estrelas presentes (só a presença, sem um plate '
        'solve de teste), a refrigeração a até um grau da temperatura alvo, a montagem rastreando e não '
        'estacionada, e a sequência em execução. Abaixo disso: a que horas o alvo atual passa esta noite pelo ponto '
        'da virada e a que altura, comparado com o nível de aviso e o limite mínimo do local (uma virada abaixo do '
        'limite mínimo será recusada), as horas sem supervisão (a sua janela ou a escuridão astronômica) e o '
        'aparelho que vai tocar o alarme, que é o conectado, com o som do alarme ligado ou não. Deixe o app aberto '
        'nesse aparelho, com o volume alto, que o Ara não confere. Um celular ou tablet precisa ficar com a tela '
        'ligada; um computador não pode suspender. Se esse aparelho é o computador Linux em que você lê isto, o Ara '
        'também confere, sem tocar nada, se ele consegue tocar um som. De outro aparelho, ele não consegue conferir.\n\n'
        'Depois de escurecer, com uma sequência em execução, o Ara mostra isto uma vez por noite; '
        '"${w.preSleepBed}" ou "${w.preSleepAdjust}" responde neste aparelho, e a lista continua aqui, com '
        '${w.preSleepRefresh}. Com uma falha, um aviso, um item que o Ara não conseguiu ler ou um alarme '
        'que não pode tocar, o Ara não diz que está tudo certo: o botão passa a dizer "${w.preSleepBedAnyway}". '
        'Você ainda pode continuar. A mensagem do ${w.shellSimpleMode} tem só o botão "${w.shellBedtimeAnswer}".',
  ),
};
