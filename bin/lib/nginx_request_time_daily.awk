BEGIN { FS="\t" }
# Nearest-rank percentile over the sorted original request samples.
function percentile(sorted, n, p) { return sorted[int((p*n + 99)/100)] }
{
  for(i=1;i<=NF;i++){
    if($i~/^time:/){split($i,t,"T");gsub(/^time:/,"",t[1]);day=t[1]}
    if($i~/^upstream_response_time:/){gsub(/^upstream_response_time:/,"",$i);rt=$i+0}
  }
  sum[day]+=rt
  count[day]++
  vals[day][count[day]]=rt
  days[day]
}
END{
  printf "Date\tAvg(ms)\tMed(ms)\tP95(ms)\tP99(ms)\tMax(ms)\tCount\n"

  m=asorti(days,sorted_d)
  if (m == 0) exit
  grand_sum=0
  grand_count=0
  for(i=m;i>=1;i--){
    d=sorted_d[i]
    avg=(count[d]>0?sum[d]/count[d]:0)
    n=asort(vals[d])
    if(n%2==1) med=vals[d][int(n/2)+1]
    else med=(vals[d][n/2]+vals[d][n/2+1])/2
    max_val=vals[d][n]
    printf "%s\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%d\n",d,avg*1000,med*1000,percentile(vals[d],n,95)*1000,percentile(vals[d],n,99)*1000,max_val*1000,count[d]
    grand_sum+=sum[d]
    grand_count+=count[d]
  }

  grand_avg=grand_sum/grand_count
  # collect all values for grand median
  k=0; for(d in vals) for(j in vals[d]) all[++k]=vals[d][j]
  n=asort(all)
  if(n%2==1) grand_med=all[int(n/2)+1]
  else grand_med=(all[n/2]+all[n/2+1])/2
  grand_max=all[n]
  printf "%s\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%d\n","ALL",grand_avg*1000,grand_med*1000,percentile(all,n,95)*1000,percentile(all,n,99)*1000,grand_max*1000,grand_count
}
