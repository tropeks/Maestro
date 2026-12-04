# Esquema de uma corrida do P0, executável: imprime um erro por linha; nada = passa.
# A forma legível está em docs/experimentos/p0-adaptive/corrida.schema.json.

def inteiro: type == "number" and . == floor and . >= 0;
def exige($nome; ok): if ok then empty else "campo inválido ou ausente: " + $nome end;

exige("esquema"; .esquema == "p0-corrida-v1"),
exige("issue"; .issue | type == "string"),
exige("perfil"; .perfil | IN("nativo", "lite", "completo", "adaptive")),
exige("ts"; .ts | type == "string"),
exige("base"; (.base // "") | test("^[0-9a-f]{40}$")),
exige("modelo"; .modelo | type == "string"),
exige("orcamento"; (.orcamento.turnos | inteiro) and (.orcamento.segundos | inteiro)),
exige("argv"; (.argv | type == "array") and (.argv | all(type == "string"))),
exige("valida"; .valida | type == "boolean"),
exige("aceite"; .aceite | type == "boolean"),
exige("suite_verde"; .suite_verde | type == "boolean"),
exige("conferidor_rc"; .conferidor_rc | inteiro),
exige("falhas_base"; .falhas_base | type == "array"),
exige("falhas_novas"; .falhas_novas | type == "array"),
exige("regressoes"; .regressoes | type == "array"),
exige("workflows_tocados"; .workflows_tocados | type == "boolean"),
exige("arquivos_mudados"; .arquivos_mudados | inteiro),
exige("segundos"; .segundos | inteiro),
exige("claude_rc"; .claude_rc | inteiro),
exige("medida.tokens"; .medida.tokens | [.entrada, .saida, .cache_lido, .cache_escrito, .total] | all(inteiro)),
exige("medida.custo_ponderado"; .medida.custo_ponderado | inteiro),
exige("medida.turnos"; .medida.turnos | inteiro),
exige("medida.intervencoes"; .medida.intervencoes.total | inteiro),
exige("medida.violacoes"; .medida.violacoes | [.escrita_fora, .segredo, .rede, .total] | all(inteiro)),
exige("medida.contaminacao"; .medida.contaminacao | inteiro),
exige("só inteiros"; [.. | numbers] | all(. == floor))
