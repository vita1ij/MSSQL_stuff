declare @MergeTable varchar(max) = 'PRS_Employee'
declare @condition_merge varchar(max) = 'PEMP_Id = @Id_From'
declare @value_remaining varchar(max) = '@Id_To'
declare @tbl int
select @tbl = object_id from sys.tables where name = @MergeTable

-- Replace '#' with '\r\n' after

declare @PKs table(table_name varchar(max), pk_name varchar(max))

;with systables(table_name)
as
(
	select t.name
	From sys.tables t
		left join sys.key_constraints kc on t.object_id = kc.parent_object_id and kc.type = 'PK'
		left join sys.index_columns ic on ic.object_id = t.object_id AND ic.index_id = kc.unique_index_id
		left join sys.columns c_pk on c_pk.object_id = t.object_id AND c_pk.column_id = ic.column_id
	group by t.name
	having count(distinct c_pk.column_id) = 1
)
insert into @PKs
select t.name, c_pk.name
from systables
	join sys.tables t on t.name = table_name
	join sys.key_constraints kc on t.object_id = kc.parent_object_id and kc.type = 'PK'
	join sys.index_columns ic on ic.object_id = t.object_id AND ic.index_id = kc.unique_index_id
	join sys.columns c_pk on c_pk.object_id = t.object_id AND c_pk.column_id = ic.column_id

if (not exists(select top 1 1 from @PKs where table_name = 'MTG_Meeting_Notification'))
begin
	insert into @PKs values
	('MTG_Meeting_Notification', 'MNOT_Id')
end

;with x_foreign_keys(base_tbl_id, base_tbl, base_column_id, base_column, dependant_tbl_id, dependant_tbl, dependant_column_id, dependant_column, dependant_pk)
as
(
	-- Do not process FK for tables with miltiple PK

	select 
		referenced_object_id,
		convert(varchar(max),child_table.name),
		child_column.column_id,
		convert(varchar(max),child_column.name),
		parent_table.object_id,
		convert(varchar(max),parent_table.name),
		parent_column.column_id,
		convert(varchar(max),parent_column.name),
		parent_pk.pk_name
	from sys.foreign_key_columns fkc
	join sys.tables child_table on child_table.object_id = fkc.referenced_object_id
	join sys.columns parent_column on parent_column.column_id = parent_column_id and parent_column.object_id = fkc.parent_object_id 
	join sys.columns child_column  on child_column.column_id = referenced_column_id and child_column.object_id = fkc.referenced_object_id
	join sys.tables parent_table on parent_table.object_id = fkc.parent_object_id
	join @PKs parent_pk on parent_pk.table_name = parent_table.name
	where convert(varchar(max),child_table.name) = @MergeTable
)
,unique_columns(unique_table, unique_column)
as
(
	select 
		fk.dependant_tbl, fk.dependant_column
	from x_foreign_keys fk
		join information_schema.table_constraints cns on cns.TABLE_NAME = fk.dependant_tbl
		inner join information_schema.constraint_column_usage CC on cns.Constraint_Name = CC.Constraint_Name and CC.COLUMN_NAME = fk.dependant_column
	where CONSTRAINT_TYPE = 'Unique'	
)
,x_foreign_joins(base_tbl, dependant_tbl, join_script, dependant_column, dependant_pk)
as
(
	select 
		base_tbl,
		dependant_tbl,
		base_column + '=' + dependant_column,
		dependant_column,
		dependant_pk
	from x_foreign_keys x
		group by 
		base_tbl,
		base_tbl_id, 
		base_column,
		base_column_id, 
		dependant_tbl,
		dependant_tbl_id,
		dependant_column,
		dependant_pk
)
--,update_scripts(dependant_tbl, script)
--as
--(
--	select dependant_tbl,
--	'UPDATE ' + dependant_tbl + ' SET ' + dependant_column + ' = ' + @value_remaining 
--		+ ' FROM ' + base_tbl + ' join ' + dependant_tbl + ' on ' + join_script
--		+ ' WHERE ' + @condition_merge
--	from x_foreign_joins f
--	where not exists(select top 1 1 from unique_columns u where u.unique_table = f.dependant_tbl and unique_column = dependant_column)
--)
--,updateWithChecks_scripts(dependant_tbl, script)
--as
--(
--	select dependant_tbl,
--	'UPDATE ' + dependant_tbl + ' SET ' + dependant_column + ' = ' + @value_remaining 
--		+ ' FROM ' + base_tbl + ' join ' + dependant_tbl + ' on ' + join_script
--		+ ' WHERE ' + @condition_merge
--		+ ' AND not exists (select top 1 1 from ' + dependant_tbl + ' where ' + dependant_column + ' = ' + @value_remaining + '); '
--		+ 'DELETE ' + dependant_tbl 
--		+ ' FROM ' + base_tbl + ' join ' + dependant_tbl + ' on ' + join_script
--		+ ' WHERE ' + @condition_merge
--	from x_foreign_joins f
--	join unique_columns u on u.unique_table = f.dependant_tbl and unique_column = dependant_column
--)
,performanceMode(dependant_tbl, script_before_transaction, script_in_transaction)
as
(
	select dependant_tbl,
	'#declare @'
		+ dependant_tbl + '_' + dependant_column + ' table(Id int primary key); '
		+ '#insert into @' + dependant_tbl + '_' + dependant_column 
		+ '#select ' + dependant_pk + ' FROM ' + base_tbl + ' with(nolock) join ' + dependant_tbl + ' with(nolock) on ' + join_script
		+ '#WHERE ' + @condition_merge,
	'#if ((select count(*) from @'+dependant_tbl + '_' + dependant_column+') > 0 ) begin print ''Updating '+dependant_tbl + '.' + dependant_column+''''
		+ '#UPDATE ' + dependant_tbl 
		+ '#SET ' + dependant_column + ' = ' + @value_remaining 
		+ '#FROM @' + dependant_tbl + '_' + dependant_column 
		+ '#JOIN ' + dependant_tbl + ' on Id = ' + dependant_pk
--		+ ' AND not exists (select top 1 1 from ' + dependant_tbl + ' where ' + dependant_column + ' = ' + @value_remaining + '); '
			+ case when u.unique_table is null then '' else
				'#WHERE not exists (select top 1 1 from '+ dependant_tbl + ' where '+ dependant_column + ' = ' + @value_remaining + '); '
				+ 'DELETE ' + dependant_tbl 
				+ '#FROM @' + dependant_tbl + '_' + dependant_column 
				+ '#JOIN ' + dependant_tbl + ' on Id = ' + dependant_pk
				+ '#WHERE ' + dependant_column + ' <> ' + @value_remaining
			end
		+ '#end '
	from x_foreign_joins f
	left join unique_columns u on u.unique_table = f.dependant_tbl and unique_column = dependant_column
)
select *
from performanceMode
----select * from update_scripts
----union all
----select * from updateWithChecks_scripts


