import readline from 'node:readline';
for await (const line of readline.createInterface({input:process.stdin})) {
  const {query}=JSON.parse(line);
  if(query==='hold')continue;
  process.stdout.write(JSON.stringify({html:`${process.pid}:${query}`})+'\n');
}
